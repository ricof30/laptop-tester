@echo off
rem Double-click this. It asks for admin (needed for disk health and temperatures) and runs the tester.
powershell -NoProfile -Command "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File \"%~dp0LaptopTester.ps1\"'"
