[Setup]
AppId={{9F84B521-729B-4B7C-A5BD-6C239E75D8F1}
AppName=Stonex ERP
AppVersion=1.0.0
AppPublisher=NTJ - Namuna Tosh Jilo
DefaultDirName={autopf}\Stonex ERP
DefaultGroupName=Stonex ERP
AllowNoIcons=yes
OutputDir=C:\Stonex_Build
OutputBaseFilename=Stonex_ERP_Setup
SetupIconFile=C:\Users\USER\OneDrive\Desktop\stonex_erp\app\windows\runner\resources\app_icon.ico
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "C:\Users\USER\OneDrive\Desktop\stonex_erp\app\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Stonex ERP"; Filename: "{app}\stonex_erp.exe"
Name: "{group}\{cm:UninstallProgram,Stonex ERP}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Stonex ERP"; Filename: "{app}\stonex_erp.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\stonex_erp.exe"; Description: "{cm:LaunchProgram,Stonex ERP}"; Flags: nowait postinstall
