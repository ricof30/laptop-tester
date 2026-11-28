# Online launcher: downloads the laptop tester and runs it as admin.
# Use on any Windows PC:  irm https://raw.githubusercontent.com/ricof30/laptop-tester/main/get.ps1 | iex
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$base = 'https://raw.githubusercontent.com/ricof30/laptop-tester/main'
$dir = Join-Path $env:TEMP 'LaptopTesterApp'
New-Item -ItemType Directory -Force $dir | Out-Null
Write-Host 'Downloading laptop tester...' -ForegroundColor Cyan
foreach ($f in 'LaptopTester.ps1', 'tester.html') { Invoke-WebRequest "$base/$f" -OutFile (Join-Path $dir $f) -UseBasicParsing }
Write-Host 'Starting. Click Yes on the admin prompt.' -ForegroundColor Cyan
Start-Process powershell -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$dir\LaptopTester.ps1`""
