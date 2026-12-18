# ESP32-C3 LED blink (ESP-IDF)

- Blinks the onboard LED on GPIO8
- prints an uptime line every 5 seconds over the serial console.

## Build & flash

```powershell
cd d:\github\scripts\elec\esp32c3\blink
.\flash.ps1            # auto-detect port
.\flash.ps1 COM3       # or pick one explicitly
```

Or manually:

```powershell
idf.py set-target esp32c3
idf.py -p COMx flash
```

## Read the serial console (tty) output

The board logs over USB serial. On Windows the "tty" is a COM port
(e.g. `COM15`); on Linux/macOS it appears as `/dev/ttyUSB0` or
`/dev/ttyACM0`.

> **Windows note:** typing `idf.py monitor` in a plain shell usually
> *opens the `.py` file in an editor* instead of running it. `idf.py`
> is a Python script, not an `.exe`, and PATH `python` is the
> Microsoft Store stub. Use `monitor.ps1` below (it invokes the real
> IDF Python at `C:\Espressif\tools\python\v6.1.1\venv`).

### Option 1 — `monitor.ps1` (recommended)

```powershell
cd d:\github\scripts\elec\esp32c3\blink
..\..\monitor.ps1          # auto-detect port
..\..\monitor.ps1 COM15     # or pick one explicitly
```

You should see lines like:

```
I (xxx) blink: Blinking LED on GPIO8 (active-low), 500ms interval; uptime every 5s
I (xxx) blink: Uptime: 00:00:05
I (xxx) blink: Uptime: 00:00:10
```

Press `Ctrl+]` to exit the monitor.

### Option 2 — flash then monitor

```powershell
.\flash.ps1
..\..\monitor.ps1
```

### Option 3 — run the real idf.py yourself

```powershell
# plain PowerShell — do NOT type bare "idf.py"
& "C:\Espressif\tools\python\v6.1.1\venv\Scripts\python.exe" `
    "C:\esp\v6.1.1\esp-idf\tools\idf.py" -p COM15 monitor
```

After putting the IDF venv/tools on PATH (the ESP-IDF PowerShell env,
or the setup block in `flash.ps1`), plain `idf.py -p COM15 monitor`
works too.

### Option 4 — standalone serial terminal

Any serial terminal works. Settings: **115200 baud, 8N1**.

- **Windows**: PuTTY / MobaXterm → connection type *Serial*,
  serial line `COM15`, speed `115200`
- **Linux/macOS**:

  ```sh
  screen /dev/ttyACM0 115200
  ```

Close any other program that has the port open before flashing —
a busy port causes `could not open port` errors.

## Find the port

```powershell
cd d:\github\scripts\elec\esp32c3
.\detect_esp.ps1              # probe likely ESP ports
.\detect_esp.ps1 -All -Json   # machine-readable output
```

## Board / pin notes

| Item        | Value                                              |
|-------------|----------------------------------------------------|
| Target      | ESP32-C3 (`idf.py set-target esp32c3`)             |
| LED GPIO    | `8` (change `BLINK_GPIO` in `main/blink.c`)        |
| LED polarity| active-LOW on most Mini / SuperMini boards         |
| Baud rate   | 115200                                             |

If the LED never lights, flip `BLINK_LED_ACTIVE_LOW` to `0` in
`main/blink.c` and rebuild.
