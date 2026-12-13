# DL24 Control

A macOS app for an **ATORCH DL24P electronic load that was modified** to run the vendor's **BW150
1.1.0** firmware with an **ESP-12F Wi-Fi module running ESPHome**. It controls the load over
**USB HID** or over **Wi-Fi** (the ESP's ESPHome web server), modelled on the vendor's Windows
"BenFang System APP": mode tiles, big readouts, set value, cut-off, time limit, ON/OFF, a live chart
with CSV and PNG export, and the load's settings page. SwiftUI, macOS 14+, no dependencies.

> **No warranty. Read [Disclaimer](#disclaimer) before you open, re-flash or modify anything.**

![Live view over USB](captures/live-usb-test-after-powercycle.png)

| Home | Settings (read over USB) | CV start notice |
|---|---|---|
| ![Home](captures/demo-home.png) | ![Settings](captures/live-usb-settings.png) | ![CV notice](captures/demo-cv-notice.png) |

## Contents

1. [The modifications](#1-the-modifications)
   1. [ESP-12F added to the load's board](#11-esp-12f-added-to-the-loads-board)
   2. [ESP firmware: ESPHome](#12-esp-firmware-esphome)
   3. [Load firmware: BW150 1.1.0 instead of DL24P 1.0.9](#13-load-firmware-bw150-110-instead-of-dl24p-109)
2. [The app](#2-the-app)
3. [What was tested](#3-what-was-tested)
4. [Original projects and sources](#4-original-projects-and-sources)
5. [License](#license)
6. [Disclaimer](#disclaimer)

## 1. The modifications

The unit is a DL24P with the newer **AC6321A board** (USB HID `0483:5750`, "ATORCH DL24 V1.0.9" as
shipped). That board also carries the footprints for a Tuya Wi-Fi module, which the DL24 firmware
ignores and the BW150 firmware talks to over the Tuya serial protocol. The approach follows
[1RandomDev/atorch-bw150-esphome](https://github.com/1RandomDev/atorch-bw150-esphome). Only this
newer board variant can take the BW150 firmware; it has the USB-C "PC-USB / HID Data" port:

<img src="docs/1randomdev/atorch-dl24-new-variant.jpg" alt="The new DL24 board variant, top side, with the USB-C PC-USB HID Data port" width="560">

*The new DL24 board variant. Photo: [1RandomDev](https://github.com/1RandomDev/atorch-bw150-esphome)
([source](https://github.com/1RandomDev/atorch-bw150-esphome/blob/c9c8a1c0857a2e13540c065446a72b1cf4f5ad13/images/atorch-dl24-new-variant.jpg)), GPL-3.0.*

### 1.1 ESP-12F added to the load's board

Two module footprints sit on the **bottom side** of the board, wired to the same 3.3 V, GND and
UART: a flat ESP-12F-sized footprint (Tuya CB3S/WB3S layout) and a slot next to the beeper for an
upright 2S module (Tuya CB2S, the BW150's stock module).

| Before | After |
|---|---|
| ![The empty Tuya module footprint on the underside of the board, an ESP-12F beside it](docs/1randomdev/esp8266-footprint.jpg) | ![The ESP-12F soldered on, with the 10 kΩ resistors and a wire along its right edge](docs/1randomdev/esp8266-soldered.jpg) |
| The empty footprint on the underside, an ESP-12F beside it | The ESP-12F soldered on, the resistors and the wire along its right edge |

*Photos: [1RandomDev](https://github.com/1RandomDev/atorch-bw150-esphome), from
[atorch-bw150-esphome](https://github.com/1RandomDev/atorch-bw150-esphome/tree/c9c8a1c0857a2e13540c065446a72b1cf4f5ad13/images),
GPL-3.0, unmodified ([details](docs/1randomdev/README.md)).*

- **ESP-12F on the flat footprint**, lying flat, **antenna toward the slot** (as in the photo).
  Seen from the bottom with the antenna down:
  - left column, top to bottom: GND, GPIO15, GPIO2, GPIO0, GPIO4, GPIO5, RXD, TXD;
  - right column, top to bottom: VCC, GPIO13, GPIO12, GPIO14, GPIO16, EN, ADC, RST.
- **Three 10 kΩ resistors** (marked "103"), as in 1RandomDev's photo above:
  - **GPIO15 to GND** (across the top two pins on the left);
  - **EN to VCC**;
  - **RST to VCC** (a wire runs down the right edge from VCC to both).
- Alternative: an **ESP-02S** (ESP8285, TYWE2S form) in the slot needs no resistors
  ([esphome/atorch-dl24-02s.yaml](esphome/atorch-dl24-02s.yaml), board `esp8285`).
- After the BW150 firmware is on the load, the screen shows the Wi-Fi symbol once the ESP talks to it.

### 1.2 ESP firmware: ESPHome

Config: [esphome/atorch-dl24-12f.yaml](esphome/atorch-dl24-12f.yaml), from 1RandomDev's
`atorch-bw150-esphome.yaml` (GPL-3.0). Changes: board `esp12e`; native API (encrypted), OTA, a
fallback AP and the web server (v3, basic auth) instead of MQTT; everything from `uart:` on is
unchanged (Tuya on the module's TX/RX at 115200 baud, logger on no UART). Put your values in
`secrets.yaml` ([example](esphome/secrets.yaml.example)). The data point scales are 1RandomDev's.

**First flash, before soldering**, with a 3.3 V USB-serial adapter (a Waveshare CP2102 board here):

| ESP-12F | Connect to |
|---|---|
| VCC | 3.3 V |
| GND | GND |
| TXD | adapter RXD |
| RXD | adapter TXD |
| EN | 10 kΩ to 3.3 V |
| RST | 10 kΩ to 3.3 V; touch to GND to reset |
| GPIO15 | 10 kΩ to GND |
| GPIO0 | GND at power-up for flash mode; open to run |
| GPIO2 | open |

- Set the CP2102 board's jumper to **3.3 V** (it sets the logic level and the VCCIO pin; 5 V can
  damage the ESP8266). Its own 3.3 V output is about 100 mA; if the ESP drops out, use a separate
  3.3 V supply of 500 mA or more with its GND joined to the adapter's.
- Build the **factory** image (ESPHome dashboard: Install, Manual download, Factory format), then
  flash it with [web.esphome.io](https://web.esphome.io) or
  `esptool.py --port /dev/cu.<port> --baud 115200 write_flash 0x0 <file>.factory.bin`.
- Take GPIO0 off GND, power-cycle, solder the module in. Later updates go over the air.

### 1.3 Load firmware: BW150 1.1.0 instead of DL24P 1.0.9

| | File | Source |
|---|---|---|
| Firmware flashed | `BW150-6321-APP-1-1-0-UPP.bin` (643,072 bytes, SHA-256 `009e6b5c344c26e8d4949293248241fa65d9d053f4577ef17e38569fe8ae99ad`), in "BW150 anti-overcharge 1.1.0" (`BW150固件升级-防过充.zip`) | ATORCH [BW150 page](http://en.atorch.cn/NewsDetail.aspx?ID=84), [zip](http://en.atorch.cn/upload/file/20250505/6388206158066897246635376.zip) |
| Flasher used | **BW600 PC Application V1.0.8**, `Load_Application.exe` (SHA-256 `80ba4378f4c616e9e2b5c99fa893ff8e3ce03c7b3816a266618ce3d64c9bcc31`), Windows | ATORCH [DL24/P page](http://en.atorch.cn/NewsDetail.aspx?ID=87), [zip](http://en.atorch.cn/upload/file/20260415/6391184967923784315103172.zip) |
| To go back | `DL24-6321-APP-1-0-9.bin` (as shipped) or `DL24-6321-APP-1-1-0`, with the same app | [1.0.9 zip](http://en.atorch.cn/upload/file/20250218/6387546619216427217340721.zip), [1.1.0 zip](http://en.atorch.cn/upload/file/20260114/6390399848614602275719555.zip) |

**Not included in this repository:** ATORCH's PC application and firmware are the vendor's files and
are not redistributed here. Download them from ATORCH's pages above and check the SHA-256. The
vendor publishes plain-HTTP links without checksums; the hashes above are of the files used.

1. On a Windows PC, with nothing on the load's input, connect the load by USB and open the BW600 PC
   Application. Note the calibration and protection values first.
2. Use its firmware update on the `.bin`. The app switches the load into its USB bootloader
   (it re-enumerates as "IAP") and sends the image, about 50 s, until "Burning completed". Keep
   USB and power connected. A transfer can time out; retry from the start.
3. If the load is left unusable, power it on **holding +** to reach the bootloader and flash a
   known-good file again (reported by [Hdy08](https://github.com/Hdy08/Atorch-Load-App); holding
   **−** enters a Wi-Fi upgrade mode instead).

On this unit afterwards: it identifies as "ATORCH BW150 V1.1.0"; screen and keys work with the
BW150 interface; settings and calibration survived (OPP stayed at the DL24P's 185 W, not the BW150's
150 W default), except the discharge cut-off, which came back as 0 V. Whether the BW150 firmware
limits power at 150 W was not tested (the supply available could not deliver more).

## 2. The app

### Download

The [Releases](../../releases) page has `DL24-Control-<version>-macOS.zip`: universal (Apple silicon and
Intel), macOS 14 or later, **signed ad hoc and not notarized**. Check its SHA-256 against the
`.sha256` file, unzip, move `DL24 Control.app` to Applications. macOS blocks the first launch:
open it once, then System Settings, Privacy & Security, **Open Anyway** (or run
`xattr -dr com.apple.quarantine "/Applications/DL24 Control.app"`). The keychain asks once for
the Wi-Fi password per version; choose Always Allow. `./release.sh <version>` builds the same zip.

### Build and run

```bash
./build-app.sh             # builds "DL24 Control.app" here and signs it
./build-app.sh --install   # and copies it to /Applications
swift test                 # protocol tests (frames, parsers, ESPHome mapping, CSV, CV start)
DL24_DEMO=1 "DL24 Control.app/Contents/MacOS/DL24Control"   # simulated load, no device
```

- **Signing:** with the first valid "Apple Development" identity in the keychain (or
  `DL24_SIGN_IDENTITY`), ad hoc when there is none. With a certificate the designated requirement
  (bundle id plus certificate) stays the same across builds, so one "Always Allow" for the Wi-Fi
  password lasts; ad hoc builds are asked again after every rebuild.
- **Captures:** `DL24_CAPTURE=captures/x.png DL24_PAGE=home|test|settings DL24_WINDOW=1360x880`
  `[DL24_CAPTURE_AFTER=seconds]`, with `DL24_DEMO=1` for the simulated load and
  `DL24_DEMO_STATE=cv-start` for the CV dialog. A capture saves the window and exits at once; on a
  live link it has only read by then.
- **Command-line checks:** `DL24Control --set-idle` (USB wake-up, below), `--selftest` (every USB
  control, read back and restored; only with nothing on the input), `--selftest-wifi` (the Wi-Fi
  controls, cross-checked over USB).

### Links

**USB** (default): HID `0483:5750`, polled every 200 ms (App settings): readings each tick,
settings every fifth tick and after each write. On attach, and after 1.5 s of silence, the app sends
the HID class request **SET_IDLE(0)**: after a power cycle this load answers nothing on macOS until
it gets one (Windows sends it during enumeration). It changes no setting.

**Wi-Fi**: the ESP's ESPHome web server (default host `atorch-dl24-12f.local`, user `admin`, the
`web_password` from the ESPHome secrets; the app keeps it in the login keychain). States come from
`/events`, commands are POSTs such as `/number/Set%20value/set?value=1.000`. The load does not send
OCP, OPP, the time limit, standby or calibration to the ESP, so those controls are disabled on
Wi-Fi.

| Control | USB command | Wi-Fi (ESPHome entity) |
|---|---|---|
| Mode CC/CV/CR/CP, set value, ON/OFF, cut-off V | 0x47-0x4A, 0x21, 0x25, 0x29 | select Mode, number Set value, switch Load enabled, number Discharge cutoff voltage |
| OCP, OPP | 0x2C, 0x2D | - |
| Over-temperature ext / MOSFET | 0x2E, 0x2F | numbers Temp limit external / MOSFET |
| Time limit | 0x31 (hours, then minutes) | - |
| Display / standby brightness, standby time | 0x22, 0x23, 0x24 | screen brightness (write-only) |
| Zero data / zero no-load current / restore defaults | 0x34 / 0x32 / 0x33 | Reset statistics / - / - |
| Charge full V / full I | read-only | full V writable |
| Calibration | read-only (writes are reported to reboot the load) | - |

### Safety

- Connecting only reads. A mode is sent only from a tile or the mode picker, never when it is
  already active; switching modes with the load on asks first.
- The load is switched on only by the ON button. "Switch the load off when the app quits" is on by
  default. Zero no-load current, zero data and restore defaults each ask first.
- BRT, PT, CT and CDC are shown but disabled: no USB command for them is known.
- **CV needs Go on at the load.** BW150 1.1.0 answers every CV start with a dialog on its own screen
  and cancels unless **Go on** is pressed there within about 6 s; USB and Wi-Fi cannot press it.
  The app says so when you switch on in CV, and tells you if the load cancelled.

  ![The load's CV dialog](docs/dl24p-cv-warning.jpg)

### Files

`Sources/DL24Core`: the USB protocol, the ESPHome mapping, CSV, the CV start watcher (unit-tested).
`Sources/DL24Control`: the app (`HIDTransport`, `USBIdle`, `WiFiTransport`, `DemoTransport`,
`LoadModel`, the views, the self-tests). `esphome/`: the ESP configs. `AppIcon.svg`: the icon,
rendered by `build-app.sh` (the other designs are in `icons/`). `captures/`: screenshots and
self-test logs.

## 3. What was tested

On this unit (BW150 1.1.0), December 2026:

- **USB self-test** (nothing on the input): modes, set value, cut-off, OCP, OPP, both temperature
  limits, time limit, brightness, standby and ON/OFF each read back changed and were restored
  ([log](captures/selftest-2026-12-13.txt)).
- **Wi-Fi self-test**: every Wi-Fi control, checked in the ESP's state and in the USB read-back
  ([log](captures/selftest-wifi-2026-12-13.txt)).
- **With a bench supply** (FNIRSI DPS-150, the load driven over Wi-Fi, its USB unplugged): CC 0.5-5 A,
  CR 12 Ω and CP 12 W; the load's and the supply's currents agreed within 0.4 %. The 10 V discharge
  cut-off switched the load off within 0.5 s. Zero data cleared the counters after a run. CV held
  10.00 V at 1.008 A once Go on was pressed. With the load on the computer's USB at the same time,
  the supply's own current reading was about 12 % low: a second ground path through the computer.
- **Highest load from that supply** (the DPS-150 fed by a USB-C PD charger, 20 V; load in CC over
  Wi-Fi; the supply's current limit 5.1 A and OPP 85 W as guards):

  | Supply set | Supply read | Load read | Result |
  |---|---|---|---|
  | 12 V, load 4 A | 3.989 A, 47.9 W | 11.75 V, 3.999 A, MOSFET 33 °C | held |
  | 12 V, load 5 A | 4.989 A, 59.9 W | 11.68 V, 4.998 A, MOSFET 38 °C | held |
  | 13 V, load 5 A | 5.001 A, **65.0 W** | 12.67 V, 4.998 A, MOSFET 43 °C | held 17 s, input still 19.97 V |
  | 14 V, load 5 A (70 W) | - | switched off by its cut-off when the input went | the supply's input under-voltage protection tripped 0.5 s into the step |
  | 13.5 V, load 5 A | 4.970 A, **67.1 W** | - | held 6 s, then switched off by hand |

  The limit here was the charger feeding the supply (about 67-70 W out), not the DPS-150 (150 W)
  and not the load (180 W class, its OPP at 185 W). The load's currents agreed with the supply's
  within 0.2 % at 4-5 A. So the load was not tested above 67 W, and whether the BW150 firmware
  enforces a 150 W limit on this unit is still open.
- ESPHome 2026.11 sends a number entity's `value` as text (`"3.20"`) and a sensor's as a number; the
  parser takes both.

## 4. Original projects and sources

- [1RandomDev/atorch-bw150-esphome](https://github.com/1RandomDev/atorch-bw150-esphome): BW150
  firmware on the DL24 with an ESPHome module; the ESP placement, resistors and the ESPHome config
  this project's configs are based on (GPL-3.0).
- [Hdy08/Atorch-Load-App](https://github.com/Hdy08/Atorch-Load-App): BW150 firmware on DL24 hardware,
  the firmware images and the bootloader recovery.
- EEVblog, [Reverse-engineering the Atorch DL24 (newer USB variant) protocol and board
  notes](https://www.eevblog.com/forum/projects/reverse-engineering-the-atorch-dl24-(newer-usb-variant)-protocol-and-board-notes/)
  (mosafet): the USB HID protocol and the web control panel the command table follows.
- EEVblog, [Atorch DL24 electronic load software](https://www.eevblog.com/forum/testgear/atorch-dl24-electronic-load-software/):
  firmware and flashing reports.
- [sophusand/atorch-dl24p-python](https://github.com/sophusand/atorch-dl24p-python): USB protocol notes.
- [syssi/esphome-atorch-dl24](https://github.com/syssi/esphome-atorch-dl24): the Bluetooth protocol
  and DL24 community issues.
- ATORCH downloads: [DL24/P](http://en.atorch.cn/NewsDetail.aspx?ID=87),
  [BW150](http://en.atorch.cn/NewsDetail.aspx?ID=84).

ATORCH, BenFang, DL24, BW150 and BW600 are names of their owners; this project is not affiliated
with or endorsed by ATORCH or any project above.

## License

- The app and everything else in this repository: [MIT](LICENSE), except:
- `esphome/`: derived from 1RandomDev's GPL-3.0 ESPHome config, under the
  [GNU GPL v3.0](esphome/LICENSE).
- `docs/1randomdev/`: 1RandomDev's photos, copied unmodified, under the
  [GNU GPL v3.0](docs/1randomdev/LICENSE) ([details](docs/1randomdev/README.md)).
- ATORCH's PC software and firmware are not part of this repository.

## Disclaimer

THIS PROJECT, ITS SOFTWARE, CONFIGURATIONS AND INSTRUCTIONS ARE PROVIDED "AS IS", WITHOUT WARRANTY
OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE, ACCURACY AND NON-INFRINGEMENT. IN NO EVENT SHALL THE AUTHORS BE
LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH IT OR ITS USE.

Opening the load, soldering a module to its board and flashing firmware that was not made for it
can void its warranty, damage it permanently ("brick" it), damage what is connected to it, and
cause overheating, fire or injury. Electronic loads sink high currents and dissipate high power;
the values shown by this app are not calibrated measurements and the app is not a safety device.
The firmware files are the vendor's and are linked, not supplied. Everything here was done on one
unit and may not apply to yours. You do all of it at your own risk.
