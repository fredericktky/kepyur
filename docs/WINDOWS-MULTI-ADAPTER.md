# Plan: several adapters, several screens, one Windows laptop

Goal: plug two or more Wi-Fi adapters into one Windows laptop and watch a different pilot from each, every
picture on its own monitor (or its own window), analog and HDZero.

Status (2026-12-11): one adapter works natively on Windows; multi-adapter not started.

- Driver: the T4U v3 has one device entry on WinUSB (`USB\VID_2357&PID_0115\123456`); the switch to USB 3 keeps it
  (the entry is keyed by serial number), so Zadig is needed once only.
- Build: `scripts/build-windows.sh` cross-builds `build/windows/kp_live.exe` and `wsdr_usbmode.exe` in Docker
  (MinGW-w64 + mipsel binutils), libusb's WinUSB backend from `third_party/libusb` (`native/cmake/libusb_windows.cmake`).
- The cause of the stalls was WinUSB, not the driver install: without the RAW_IO pipe policy WinUSB passes queued
  reads to the USB stack one at a time, and 40 MS/s missed every other bank. With RAW_IO on (patched into the
  build's copy of libusb), stream tests on a USB 3 port: 40 MS/s 90 % of banks (4 restarts in 20 s), 20 MS/s
  97.6 % (1 restart). A browser cannot set RAW_IO, which is why the web version tops out near half of 40 MS/s.
- Most of what 40 MS/s still lost was USB power saving (WINDOWS-USB-POWER.md): stalls that restart the stream.
  With it off, two 20 s tests at 40 MS/s: 97.5 % (1 restart) and 99.5 % (no restart). What is left is the odd bank
  the host collects a fraction of a millisecond late (Windows scheduling).
- The adapter disconnected and reconnected every 10–20 s, even unused: Windows' USB 3 link power management and
  USB selective suspend. Both off in the power plan fixes it: [WINDOWS-USB-POWER.md](WINDOWS-USB-POWER.md).
- Scan (both systems) and watch run end to end. Picture not yet seen: no transmitter was on during the test.
  To watch: `scripts\windows\watch.cmd 5769` (analog) or `scripts\windows\watch.cmd 5732 hdz`.

## Why not WebUSB

- **Throughput.** Every WebUSB transfer goes through JavaScript and the browser. On Windows it carries about
  half of 40 MS/s (the local note in `native/radio/radio.cpp`), so HDZero (40 MS/s) is out, and several
  adapters in one browser share that same limit.
- **The USB 3 switch.** The 8812BU comes up at USB 2 and `usb3` (`web/kepyur_web.cpp`) switches it to USB 3.
  It re-enumerates, and Windows may treat the USB 3 device as a new one and bind the stock Realtek driver to it
  again, so the browser can no longer open it. Likely cause of "it doesn't work on Windows": unconfirmed.
- **One adapter by design.** The page connects by itself only when exactly one adapter is paired
  (`web/app/src/App.svelte`), and `usb3()` switches the first matching device it finds.

What already helps: wifi-sdr can open a given adapter by USB bus and port
(`third_party/wifi-sdr/src/session.cpp`, `Receiver::open(pid, settings, bus, port, fd)`). Kepyur passes
"any" today (`rx->open(wsdr::kPid8812bu, s, -1, {}, fd)` in `native/radio/radio.cpp`). Native libusb on
WinUSB has no browser in the way, so 40 MS/s and HDZero are realistic.

## Step 0: drivers (setup, no code)

1. In Zadig (Options → List All Devices), put **WinUSB** on each adapter.
2. Let the app (or `wsdr_usbmode`) switch it to USB 3, open Zadig again, and put WinUSB on the device that
   appears after the switch as well.
3. Give each adapter its own fixed USB port: the port is how kepyur will tell them apart.

Check: Device Manager shows each adapter under "Universal Serial Bus devices" with WinUSB, before and after the
switch.

## Step 1: quick multi-screen with `kp_live`

Small change, no new UI. Each adapter gets its own `kp_live` process and its own `ffplay` window.

1. **Build on Windows.** `scripts/build-desktop.sh` assumes Linux and nix-shell. Add a Windows path:
   MSYS2 UCRT64 (gcc, cmake, ninja, `mingw-w64-ucrt-x86_64-libusb`) or MSVC + vcpkg `libusb`. Fix whatever
   POSIX-only bits turn up (signals, thread pinning in `native/radio/cores.cpp`).
2. **List adapters.** `kp_live --list`: each supported adapter's bus, port path, speed (USB 2/3) and USB ID.
3. **Pick one.** `--bus N` and `--port 1.4` on `kp_live`, through a new `Radio::open(int fd, int bus,
   std::string port)` to `rx->open(wsdr::kPid8812bu, s, bus, port, fd)`. `Radio::reopen()` keeps the same
   bus/port.
4. **Switch the right one.** The USB 3 switch (`wsdr::request_usb3`) is given that adapter's bus/port, not
   the first match. After the switch the port path can change (USB 3 side of the hub): find it again by USB
   ID on the same physical port, and log both.
5. **Measure.** `kp_live --test 1 60 --port X` on each adapter alone, then all at once. Note drops and CPU.
6. **Watch.** One command per adapter:

   ```powershell
   kp_live --watch 5769 --kind hdz --port 1.4 --frames | ffplay -f rawvideo -pixel_format rgb0 -video_size 960x720 -framerate 60 -fflags nobuffer -i -
   ```

   Drag each `ffplay` window to its monitor and press `F` for full screen.

Done when: two adapters stream at the same time, each its own pilot, each on its own screen, for 10 minutes
without a reopen.

## Step 2: a proper Windows app with the same screens

Keep the Svelte UI (`web/app`), swap WebUSB for a local native helper.

1. **Helper (`kepyur-host.exe`).** Native C++: owns every adapter, one `Radio` per adapter, each on its own
   threads. Serves on `localhost` only:
   - the built site (as `web/serve.mjs` does today), and
   - a WebSocket per adapter: the same text commands the worker takes now (`open`, `channels`, `scan`,
     `watch`, `diversity`, ...), status JSON once a second, frames as binary messages.
2. **Web backend.** A second backend beside `public/worker.js` with the same interface as
   `src/lib/radio.js`, talking to the helper. Picked when the helper answers; WebUSB stays for people
   without it.
3. **One window per adapter.** `http://localhost:8080/?adapter=1.4` (port path), or a picker on the start
   screen listing what the helper sees. Each window remembers its adapter and its last channel.
4. **Screens.** Full screen (`F`) per window. Later: the installed app (PWA, or a WebView2 shell) opens one
   window per adapter on the monitor it was on last time.

Done when: the laptop shows N windows, each with the phone app's screens, each driving its own adapter.

## Step 3: limits to plan around

- **USB bandwidth.** Each adapter at 40 MS/s is a large, steady stream. Spread adapters over different USB
  controllers (both sides of the laptop, a USB-C port), not one hub. Step 1's test says how many fit.
- **CPU.** Each HDZero watch is a full decoder. Diversity **Best** costs less than **Combine**. Expect roughly
  two HDZero or three to four analog streams on a laptop; measure instead of trusting this.
- **Power.** Adapters that drop out under load want a powered hub.
- **Scanning.** Scan with one adapter, then hand out the found pilots to the others: one scan, not N.

## Open questions

- Which driver Windows shows on the adapter after the USB 3 switch (confirms or rules out the Step 0 cause).
- Whether the WebUSB page should stay as the fallback, or the helper becomes the only Windows path.
- How many adapters and monitors the target laptop really has to drive.
