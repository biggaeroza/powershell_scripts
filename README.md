# powershell_scripts

A collection of PowerShell scripts.

## Running a script

Windows blocks unsigned scripts by default. To allow local scripts for your account:

```powershell
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

A script downloaded from the internet is marked as such; unblock it after reading it:

```powershell
Unblock-File .\script.ps1
```
