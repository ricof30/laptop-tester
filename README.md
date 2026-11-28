# Laptop Tester

Checks a used Windows laptop before you buy it: battery health, drive health, RAM, Windows activation, hardware errors, a CPU stress test, then a page for testing the screen, keyboard, touchpad, speakers, mic and webcam.

## Run it online (no USB)

Open PowerShell on the laptop (Start → type `powershell` → Enter) and paste:

```powershell
irm https://raw.githubusercontent.com/ricof30/laptop-tester/main/get.ps1 | iex
```

Click **Yes** on the admin prompt. Takes about 2 minutes, then the report opens in the browser.

## Run it from USB

Copy this folder to a USB stick and double-click `Run-Tester.bat`.

Everything is read-only: it changes nothing on the laptop. Files go to `%TEMP%\LaptopTester`.
