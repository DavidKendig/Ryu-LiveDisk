<#
.SYNOPSIS
  Creates a VirtualBox VM for Ryū OS and attaches the ISO.

.EXAMPLE
  .\tools\create-vbox-vm.ps1 -Start
  .\tools\create-vbox-vm.ps1 -Name "Ryu OS (EFI)" -Efi -MemoryMB 2048
#>
param(
    [string]$Iso = "",
    [string]$Name = "Ryu OS",
    [int]$MemoryMB = 4096,   # 2048 works; 4096 is comfortable with several Craft Apps open
    [int]$Cpus = 4,
    [int]$VramMB = 128,
    [switch]$Efi,            # UEFI firmware instead of BIOS (both boot the ISO)
    [switch]$Enable3D,       # VMSVGA 3D: hardware GL for apps via Mesa's svga driver
    [switch]$Start
)
$ErrorActionPreference = "Stop"

$vbm = (Get-Command VBoxManage.exe -ErrorAction SilentlyContinue).Source
if (-not $vbm) { $vbm = Join-Path $env:ProgramFiles "Oracle\VirtualBox\VBoxManage.exe" }
if (-not (Test-Path $vbm)) { throw "VBoxManage not found - install VirtualBox 7 first (https://www.virtualbox.org)" }

if (-not $Iso) {
    # The Ryū OS build puts the finished ISO in this repository's iso folder.
    $Iso = Get-ChildItem (Join-Path $PSScriptRoot "..\iso\RyuOS-*.iso") -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime | Select-Object -Last 1 -ExpandProperty FullName
}
if (-not $Iso -or -not (Test-Path $Iso)) { throw "ISO not found; pass -Iso <path>" }

function VBox { & $vbm @args; if ($LASTEXITCODE -ne 0) { throw "VBoxManage $($args -join ' ') failed" } }

VBox createvm --name $Name --ostype Linux_64 --register
VBox modifyvm $Name `
    --memory $MemoryMB --cpus $Cpus `
    --firmware $(if ($Efi) { "efi" } else { "bios" }) `
    --graphicscontroller vmsvga --vram $VramMB --accelerate-3d $(if ($Enable3D) { "on" } else { "off" }) `
    --mouse usbtablet --keyboard ps2 --usb-xhci on `
    --audio-driver default --audio-controller hda --audio-enabled on --audio-out on `
    --nic1 nat --nic-type1 82540EM `
    --rtc-use-utc on --paravirt-provider kvm `
    --boot1 dvd --boot2 disk --boot3 none --boot4 none
VBox storagectl $Name --name "IDE" --add ide --controller PIIX4
VBox storageattach $Name --storagectl "IDE" --port 1 --device 0 --type dvddrive --medium $Iso
if ($Efi) { VBox setextradata $Name "VBoxInternal2/EfiGraphicsResolution" "1280x800" }

Write-Host "Created VM '$Name' with $Iso"
if ($Start) { VBox startvm $Name }
