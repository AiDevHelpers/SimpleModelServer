; SimpleModelServer installer (Inno Setup 6). Replaces the WiX/MSI package in src\Installers\wix.
;
; Built by installer\build-installer.ps1, which publishes the payloads and passes them in as
; preprocessor defines. Compile by hand with:
;   ISCC.exe /DMyAppVersion=1.0.42 /DMyAppNumericVersion=1.0.42.0 /DServerDir=... SimpleModelServer.iss
;
; What it does, matching the WiX package it replaces:
;   - installs the router/service payload to {autopf}\SimpleModelServer (required)
;   - optional: chat app, Visual Studio extension, VS Code extension (Components page, Custom setup)
;   - registers the "SimpleModelServer" Windows service (LocalSystem, auto start, same restart
;     schedule as the WiX package), stops it before files are replaced and starts it afterwards
;   - registers the netsh URL ACL for the router's HttpListener prefix, read from the config
;     when one exists, else localhost:11435
;   - warns (never blocks) if ollama is not on PATH, since the router cannot become healthy without it
;
; Deliberately NOT done: writing SimpleModelServer.config.json. The server writes the full stock
; config (models included) itself on first run. A partial config written here would be left alone
; by that step and produce a config with no models, which is the failure that motivated the
; config-schema fix.
;
; Uninstall removes the service and URL ACL but keeps %ProgramData%\SimpleModelServer (config and
; the Ollama model store), so an upgrade or reinstall does not lose either.

#ifndef MyAppVersion
  #define MyAppVersion "0.0.0-dev"
#endif
#ifndef MyAppNumericVersion
  #define MyAppNumericVersion "0.0.0.0"
#endif
#ifndef ServerDir
  #define ServerDir "..\build\staging\installer\server"
#endif
#ifndef RepoRoot
  #define RepoRoot ".."
#endif
#ifndef OutputDir
  #define OutputDir "..\build\dist\installer"
#endif

#define MyAppName "Simple Model Server"
#define MyAppPublisher "Richard Sperry"
#define MyServiceName "SimpleModelServer"
#define MyServerExe "SimpleModelServer.Server.exe"

[Setup]
; AppId is this installer's identity for upgrades. It must never change. It is NOT the WiX
; UpgradeCode (7ADD086D-...), so an installed MSI is detected by the migration check in
; InitializeSetup instead of being upgraded in place.
AppId={{1D874A35-B2CB-4702-8C54-A88AB6F34AB5}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
VersionInfoVersion={#MyAppNumericVersion}
VersionInfoProductVersion={#MyAppNumericVersion}
DefaultDirName={autopf}\SimpleModelServer
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
UninstallDisplayName={#MyAppName} {#MyAppVersion}
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=admin
OutputDir={#OutputDir}
OutputBaseFilename=SimpleModelServer-Setup-{#MyAppVersion}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; The service must be stopped and restarted by this installer; Restart Manager would close it
; without restarting it.
CloseApplications=no
RestartIfNeededByRun=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Types]
Name: "full"; Description: "Service and router (recommended)"
Name: "custom"; Description: "Custom"; Flags: iscustom

[Components]
Name: "server"; Description: "Router service (required)"; Types: full custom; Flags: fixed
#ifdef HasChat
Name: "chat"; Description: "Chat app (desktop client)"; Types: custom
#endif
#ifdef HasVsExtension
Name: "vsext"; Description: "Visual Studio extension (.vsix, installed manually)"; Types: custom
#endif
#ifdef HasVsCodeExtension
Name: "vscode"; Description: "VS Code extension (.vsix, installed manually)"; Types: custom
#endif
#ifdef HasTokenSaver
Name: "tokensaver"; Description: "TokenSaver MCP (tool server for AI coding assistants, Windows service)"; Types: custom
#endif

[Dirs]
; The ProgramData folder holds the config and the Ollama model store. It is never removed.
Name: "{commonappdata}\SimpleModelServer"; Flags: uninsneveruninstall

[Files]
Source: "{#ServerDir}\*"; DestDir: "{app}"; Excludes: "*.pdb"; Components: server; \
  Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#RepoRoot}\src\Server\SimpleModelServer.Server\AI_INSTRUCTIONS_REMOTE_ROUTER.md"; \
  DestDir: "{commonappdata}\SimpleModelServer"; Components: server; Flags: ignoreversion
#ifdef HasChat
Source: "{#ChatDir}\*"; DestDir: "{app}\Chat"; Components: chat; Excludes: "*.pdb"; \
  Flags: ignoreversion recursesubdirs createallsubdirs
#endif
#ifdef HasVsExtension
Source: "{#VsExtensionVsix}"; DestDir: "{app}\Extensions"; DestName: "SimpleModelServer.Extensions.VS.vsix"; \
  Components: vsext; Flags: ignoreversion
#endif
#ifdef HasVsCodeExtension
Source: "{#VsCodeExtensionVsix}"; DestDir: "{app}\Extensions"; DestName: "SimpleModelServer.Extensions.VSCode.vsix"; \
  Components: vscode; Flags: ignoreversion
#endif
#ifdef HasTokenSaver
Source: "{#TokenSaverMsi}"; DestDir: "{app}\TokenSaver"; DestName: "TokenSaver-Setup.msi"; \
  Components: tokensaver; Flags: ignoreversion
#endif

[UninstallDelete]
Type: files; Name: "{commonappdata}\SimpleModelServer\AI_INSTRUCTIONS_REMOTE_ROUTER.md"
#ifdef HasTokenSaver
Type: filesandordirs; Name: "{app}\TokenSaver"
#endif

[Code]
const
  ServiceName = '{#MyServiceName}';
  UrlAclDefaultHost = 'localhost';
  UrlAclDefaultPort = '11435';
  ServiceDescription = 'Manages the local Ollama instance and exposes a draft-pair router for AI coding tools.';
  MsiUninstallKey = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall';
  GroupName = 'AiDevTools';

var
  AddUserPage: TInputOptionWizardPage;

{ Asks whether the account running setup joins the AiDevTools group. The first choice is the default. }
procedure InitializeWizard();
begin
  AddUserPage := CreateInputOptionPage(wpSelectComponents, 'Service access',
    'Control Simple Model Server without UAC',
    'The AiDevTools group can start, stop, restart and reconfigure the service. Add the current user to it?', True, False);
  AddUserPage.Add('Yes: add ' + GetEnv('USERDOMAIN') + '\' + GetUserNameString() + ' to the AiDevTools group');
  AddUserPage.Add('No: do not add the user');
  AddUserPage.Values[0] := True;
end;


function RunQuiet(const Program_, Params: String): Integer;
var
  ResultCode: Integer;
begin
  if not Exec(Program_, Params, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
    ResultCode := -1;
  Result := ResultCode;
end;

function Sc(const Params: String): Integer;
begin
  Result := RunQuiet(ExpandConstant('{sys}\sc.exe'), Params);
end;

function NetExe(const Params: String): Integer;
begin
  Result := RunQuiet(ExpandConstant('{sys}\net.exe'), Params);
end;

function NetshExe(const Params: String): Integer;
begin
  Result := RunQuiet(ExpandConstant('{sys}\netsh.exe'), Params);
end;

function ServiceExists(): Boolean;
begin
  Result := Sc('query ' + ServiceName) = 0;
end;

function ServiceIsRunning(): Boolean;
begin
  { A pipe only works through cmd.exe; passing it to sc.exe directly would not filter anything. }
  Result := RunQuiet(ExpandConstant('{sys}\cmd.exe'),
                     '/c sc query ' + ServiceName + ' | find "RUNNING" >nul') = 0;
end;

{ Reads a top-level-ish JSON value by key from the config text. Handles the quoted-string and
  bare-number forms the router writes. Good enough for routerHost/routerPort in the config the
  router itself produces; it is not a general JSON parser. }
function JsonValueOf(const Text, Key: String; var Value: String): Boolean;
var
  P: Integer;
  S: String;
begin
  Result := False;
  Value := '';
  P := Pos('"' + Key + '"', Text);
  if P = 0 then
    exit;
  S := Copy(Text, P + Length(Key) + 2, Length(Text));
  P := Pos(':', S);
  if P = 0 then
    exit;
  S := Trim(Copy(S, P + 1, Length(S)));
  if (Length(S) > 0) and (S[1] = '"') then
  begin
    Delete(S, 1, 1);
    P := Pos('"', S);
    if P = 0 then
      exit;
    Value := Copy(S, 1, P - 1);
  end
  else
  begin
    P := 1;
    while (P <= Length(S)) and (S[P] >= '0') and (S[P] <= '9') do
      P := P + 1;
    Value := Copy(S, 1, P - 1);
  end;
  Result := Value <> '';
end;

{ The URL the router will listen on, from the config when it already exists (upgrade or reinstall),
  otherwise the stock default. The server writes the stock config on first start, after this
  runs, so a fresh install correctly falls through to the default. }
function RouterUrl(): String;
var
  ConfigPath, Host, Port: String;
  Raw: AnsiString;
begin
  Host := UrlAclDefaultHost;
  Port := UrlAclDefaultPort;
  ConfigPath := ExpandConstant('{commonappdata}\SimpleModelServer\SimpleModelServer.config.json');
  if FileExists(ConfigPath) and LoadStringFromFile(ConfigPath, Raw) then
  begin
    JsonValueOf(String(Raw), 'routerHost', Host);
    JsonValueOf(String(Raw), 'routerPort', Port);
  end;
  Result := 'http://' + Host + ':' + Port + '/';
end;

procedure EnsureUrlAcl(const Url: String);
begin
  { `netsh http show urlacl` lists a reservation; grep for it so re-running is a no-op. }
  if RunQuiet(ExpandConstant('{sys}\cmd.exe'),
              '/c netsh http show urlacl url=' + Url + ' | find "Reserved URL" >nul') <> 0 then
    NetshExe('http add urlacl url=' + Url + ' user=Everyone');
end;

procedure StopServiceIfRunning();
begin
  if ServiceExists() and ServiceIsRunning() then
    { `net stop` waits until the service has actually stopped, so files are not replaced under a
      running process. }
    NetExe('stop ' + ServiceName + ' /y');
end;

{ The SID of the account running setup, read from whoami, or '' when it cannot be read. }
{ SID of the AiDevTools local group, or '' when it cannot be read. }
function GroupSid(): String;
var
  OutFile: String;
  Raw: AnsiString;
begin
  Result := '';
  OutFile := ExpandConstant('{tmp}\sms-group-sid.txt');
  if RunQuiet(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
      '-NoProfile -Command "(New-Object System.Security.Principal.NTAccount(''' + GroupName + ''')).Translate([System.Security.Principal.SecurityIdentifier]).Value | Out-File -Encoding ascii -FilePath ''' + OutFile + '''"') <> 0 then
    exit;
  if not LoadStringFromFile(OutFile, Raw) then
    exit;
  DeleteFile(OutFile);
  Result := Trim(String(Raw));
end;

{ Creates the AiDevTools group if it is missing. The error when it already exists is ignored. }
procedure EnsureGroup();
begin
  NetExe('localgroup ' + GroupName + ' /add');
end;

{ Adds the account that ran setup to the group. The error when it is already a member is ignored. }
procedure AddCurrentUserToGroup();
begin
  NetExe('localgroup ' + GroupName + ' "' + GetEnv('USERDOMAIN') + '\' + GetUserNameString() + '" /add');
end;

{ The service's security descriptor (SDDL, its D: part), or '' when it cannot be read. }
function ServiceSddl(): String;
var
  OutFile: String;
  Raw: AnsiString;
  P, Q: Integer;
  S: String;
begin
  Result := '';
  OutFile := ExpandConstant('{tmp}\sms-sddl.txt');
  if RunQuiet(ExpandConstant('{sys}\cmd.exe'), '/c sc sdshow ' + ServiceName + ' > "' + OutFile + '"') <> 0 then
    exit;
  if not LoadStringFromFile(OutFile, Raw) then
    exit;
  DeleteFile(OutFile);
  S := String(Raw);
  P := Pos('D:', S);
  if P = 0 then
    exit;
  Q := P;
  while (Q <= Length(S)) and (S[Q] > ' ') do
    Q := Q + 1;
  Result := Copy(S, P, Q - P);
end;

{ Lets the AiDevTools group start, stop, restart and reconfigure this service without UAC. Members are added on the
  setup page; uninstall removes the service and the grant with it. }
procedure GrantServiceControl();
var
  Sid, Sddl, Updated: String;
  I: Integer;
begin
  Sid := GroupSid();
  Sddl := ServiceSddl();
  if (Sid = '') or (Sddl = '') then
    exit;
  I := Pos('S:(', Sddl);
  if I > 0 then
    Updated := Copy(Sddl, 1, I - 1) + '(A;;RPWPDCLCCCLORC;;;' + Sid + ')' + Copy(Sddl, I, Length(Sddl))
  else
    Updated := Sddl + '(A;;RPWPDCLCCCLORC;;;' + Sid + ')';
  Sc('sdset ' + ServiceName + ' ' + Updated);
end;

procedure ConfigureService();
var
  ExePath, BinPath: String;
begin
  ExePath := ExpandConstant('{app}\{#MyServerExe}');
  { binPath must be one quoted argument for sc.exe, with the exe path quoted inside it. }
  BinPath := '\"' + ExePath + '\" --service';
  if ServiceExists() then
    Sc('config ' + ServiceName + ' binPath= "' + BinPath + '" start= auto')
  else
    Sc('create ' + ServiceName + ' binPath= "' + BinPath + '" start= auto DisplayName= "{#MyAppName}"');
  Sc('description ' + ServiceName + ' "' + ServiceDescription + '"');
  { Same schedule as the WiX package: restart after 5s, 10s, then 30s; failure counter resets daily. }
  Sc('failure ' + ServiceName + ' reset= 86400 actions= restart/5000/restart/10000/restart/30000');
  EnsureGroup();
  if AddUserPage.Values[0] then
    AddCurrentUserToGroup();
  GrantServiceControl();
end;

function MsiInstallPresent(): Boolean;
var
  Keys: TArrayOfString;
  I: Integer;
  KeyPath, DisplayName, UninstallString: String;
begin
  Result := False;
  if not RegGetSubkeyNames(HKLM64, MsiUninstallKey, Keys) then
    exit;
  for I := 0 to GetArrayLength(Keys) - 1 do
  begin
    KeyPath := MsiUninstallKey + '\' + Keys[I];
    if RegQueryStringValue(HKLM64, KeyPath, 'DisplayName', DisplayName) and
       (DisplayName = '{#MyAppName}') and
       RegQueryStringValue(HKLM64, KeyPath, 'UninstallString', UninstallString) and
       (Pos('msiexec', LowerCase(UninstallString)) > 0) then
    begin
      Result := True;
      exit;
    end;
  end;
end;

{ True when a queued file operation (PendingFileRenameOperations) touches this app's files.
  Other queued operations (temp files, rollback files) are stale and must not block setup. }
function PendingRenameTouchesApp(): Boolean;
var
  Entries: String;
begin
  Result := False;
  if RegQueryMultiStringValue(HKLM, 'SYSTEM\CurrentControlSet\Control\Session Manager',
       'PendingFileRenameOperations', Entries) then
    Result := Pos('simplemodelserver', LowerCase(Entries)) > 0;
end;

function RebootPending(): Boolean;
begin
  Result :=
    PendingRenameTouchesApp() or
    RegKeyExists(HKLM, 'SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') or
    RegKeyExists(HKLM, 'SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired');
end;

function InitializeSetup(): Boolean;
begin
  Result := True;
  if RebootPending() then
  begin
    MsgBox('A Windows restart is pending from a previous update or install. ' +
           'Restart the computer, then run this setup again.', mbCriticalError, MB_OK);
    Result := False;
  end
  else if MsiInstallPresent() then
  begin
    MsgBox('A previous Simple Model Server installation from the MSI package is present. ' +
           'Uninstall it from Apps & Features first, then run this setup again. ' +
           'Your configuration and models in %ProgramData%\SimpleModelServer are kept.',
           mbCriticalError, MB_OK);
    Result := False;
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  StopServiceIfRunning();
end;

#ifdef HasTokenSaver
{ TokenSaver MCP is a separate Windows installer. It is installed silently when its component is
  selected. A marker file records that this setup installed it, so uninstall removes only that. }
const
  TokenSaverMarkerName = 'installed-by-simplemodelserver.txt';

function TokenSaverMsiPath(): String;
begin
  Result := ExpandConstant('{app}\TokenSaver\TokenSaver-Setup.msi');
end;

function TokenSaverLogPath(): String;
begin
  Result := ExpandConstant('{commonappdata}\SimpleModelServer\tokensaver-msi.log');
end;

function TokenSaverMarkerPath(): String;
begin
  Result := ExpandConstant('{app}\TokenSaver\') + TokenSaverMarkerName;
end;

procedure InstallTokenSaverMcp();
var
  ResultCode: Integer;
begin
  if not Exec(ExpandConstant('{sys}\msiexec.exe'),
       '/i "' + TokenSaverMsiPath() + '" /qn /norestart /l*v "' + TokenSaverLogPath() + '"',
       '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
    ResultCode := -1;
  { 3010 means success, with a reboot needed. This setup does not reboot. }
  if (ResultCode = 0) or (ResultCode = 3010) then
    SaveStringToFile(TokenSaverMarkerPath(), 'installed by SimpleModelServer setup' + #13#10, False)
  else
    MsgBox('TokenSaver MCP did not install (msiexec exit code ' + IntToStr(ResultCode) + '). ' +
           'The log is at ' + TokenSaverLogPath() + '.', mbError, MB_OK);
end;

procedure UninstallTokenSaverMcp();
var
  ResultCode: Integer;
begin
  { Only remove what this setup installed. A TokenSaver MSI installed another way is left alone. }
  if not FileExists(TokenSaverMarkerPath()) then
    Exit;
  if not Exec(ExpandConstant('{sys}\msiexec.exe'),
       '/x "' + TokenSaverMsiPath() + '" /qn /norestart /l*v "' + TokenSaverLogPath() + '"',
       '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
    ResultCode := -1;
  if (ResultCode <> 0) and (ResultCode <> 3010) then
    MsgBox('TokenSaver MCP was not removed (msiexec exit code ' + IntToStr(ResultCode) + '). ' +
           'Remove it from Apps & Features. The log is at ' + TokenSaverLogPath() + '.', mbError, MB_OK);
end;
#endif

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
  begin
    ConfigureService();
    EnsureUrlAcl(RouterUrl());
    { Start if it was running before the upgrade, or on a fresh install. }
    NetExe('start ' + ServiceName);
    if RunQuiet(ExpandConstant('{sys}\cmd.exe'), '/c where ollama >nul 2>&1') <> 0 then
      MsgBox('Simple Model Server was installed, but ollama was not found on PATH. ' +
             'The router will not become healthy until Ollama is installed (https://ollama.com/download). ' +
             'Restart the SimpleModelServer service after installing it.',
             mbInformation, MB_OK);
#ifdef HasTokenSaver
    if WizardIsComponentSelected('tokensaver') then
      InstallTokenSaverMcp();
#endif
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
  begin
#ifdef HasTokenSaver
    UninstallTokenSaverMcp();
#endif
    if ServiceExists() then
    begin
      NetExe('stop ' + ServiceName + ' /y');
      Sc('delete ' + ServiceName);
    end;
    NetshExe('http delete urlacl url=' + RouterUrl());
  end;
  if CurUninstallStep = usPostUninstall then
    MsgBox('Your configuration and models were kept in ' +
           ExpandConstant('{commonappdata}\SimpleModelServer') +
           '. Delete that folder to remove them.', mbInformation, MB_OK);
end;
