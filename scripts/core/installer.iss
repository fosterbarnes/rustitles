; The same in every project. pack.ps1 passes the names and version.
; Anything only this project needs goes in project.iss beside this file, which is included if it exists.
#ifndef AppId
  #error Build this with pack.ps1
#endif

[Setup]
AppId={#AppId}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
AppSupportURL={#AppURL}
VersionInfoVersion={#AppVersion}
DefaultDirName={autopf}\{#AppName}
PrivilegesRequired=lowest
#if Arch == "x64"
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
#elif Arch == "x86"
ArchitecturesAllowed=x86compatible
#else
ArchitecturesAllowed={#Arch}
ArchitecturesInstallIn64BitMode={#Arch}
#endif
OutputDir=..\..\publish
OutputBaseFilename={#OutputName}
Compression=lzma2/max
SolidCompression=yes
CloseApplications=yes
RestartApplications=no
UninstallDisplayIcon={app}\{#AppExeName}
WizardStyle=modern dark
WizardBackColor=#1B1B1B
WizardImageBackColor=#1B1B1B
WizardSmallImageBackColor=#1B1B1B
SetupIconFile=..\..\res\icon\icon.ico
WizardImageFile=..\..\res\icon\installer-wizard-large.png
WizardSmallImageFile=..\..\res\icon\installer-wizard-small.png
LicenseFile=..\..\LICENSE
DisableWelcomePage=no
DisableProgramGroupPage=yes

[Tasks]
Name: startmenuicon; Description: "Create a Start Menu shortcut"; GroupDescription: "{cm:AdditionalIcons}"
Name: desktopicon; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\..\publish\build\windows-{#Arch}\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: startmenuicon
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

#ifexist "project.iss"
  #include "project.iss"
#endif

[Code]
procedure InitializeWizard;
begin
  WizardForm.LicenseAcceptedRadio.Checked := True;
end;

// Windows can't delete a program while it runs. Uninstalling would leave it behind with no way to remove it.
function IsAppRunning: Boolean;
var
  Exe: TFileStream;
begin
  Result := False;
  if not FileExists(ExpandConstant('{app}\{#AppExeName}')) then
    Exit;
  try
    Exe := TFileStream.Create(ExpandConstant('{app}\{#AppExeName}'), fmOpenReadWrite);
    Exe.Free;
  except
    Result := True;
  end;
end;

<event('InitializeUninstall')>
function WaitForAppToClose: Boolean;
begin
  Result := True;
  while Result and IsAppRunning do
    Result := SuppressibleMsgBox('{#AppName} is still running. Close it, then click OK.' + #13#10#13#10 +
      'If you don''t see its window, look for its icon next to the clock.', mbError, MB_OKCANCEL, IDCANCEL) = IDOK;
end;
