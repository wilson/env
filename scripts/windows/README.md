# Bootstrapping on a new Windows machine

To solve the "chicken and egg" issue of not yet having git to clone this repo:

```powershell
Invoke-WebRequest https://raw.githubusercontent.com/wilson/env/master/scripts/windows/bootstrap.ps1 -OutFile $env:TEMP\bootstrap.ps1
powershell -ExecutionPolicy Bypass -File $env:TEMP\bootstrap.ps1 -DryRun
powershell -ExecutionPolicy Bypass -File $env:TEMP\bootstrap.ps1
& "$env:USERPROFILE\scoop\shims\git.exe" clone https://github.com/wilson/env.git "$env:USERPROFILE\.dotfiles"
Remove-Item $env:TEMP\bootstrap.ps1
```
