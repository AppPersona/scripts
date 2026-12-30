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
 
## install.ps1: install with winget
 
Right-click and choose **Run with PowerShell**. Needs winget (App Installer).
 
- Installs each package from the `winget` source.
- **Accepts package and source license agreements for you.**
- Some installers ask for admin approval.
 
## Before you run
 
Windows may warn about or block downloaded scripts. Open the file in Notepad first and check the package list.
 
## License
 
MIT, see [LICENSE](LICENSE).
 
