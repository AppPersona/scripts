# AppPersona scripts

Bulk download and bulk install for your AppPersona queue and collections.
The files you get from the site list your own packages; the ones here are examples.

## download.cmd: download installers

Double-click it. No admin rights needed.

- Saves to `Downloads\AppPersona Download Manager`.
- Downloads each file from the address in its package list.
- Checks SHA-256 where a hash is listed. On a mismatch it asks whether to keep or delete (default: delete).
- Does not install anything.

It runs PowerShell with `-ExecutionPolicy Bypass` for that run only.

**You may see an "unknown publisher" warning.** This is normal for unsigned scripts downloaded from the internet. Choose **Run** to continue.

## install.ps1: install with winget

Needs winget (App Installer). Open the folder containing the file, right-click an empty area, choose **Open in Terminal**, then run:

```
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

Replace `install.ps1` with the name of your downloaded file. This allows the script for that run only and doesn't change your settings.

If you have already allowed PowerShell scripts on your PC, you can instead right-click the file and choose **Run with PowerShell**.

- Installs each package from the `winget` source.
- **Accepts package and source license agreements for you.**
- Some installers ask for admin approval.

## Before you run

These are plain text files. You can open them in Notepad to see the package list and exactly what they do.

## License

MIT, see [LICENSE](LICENSE).
