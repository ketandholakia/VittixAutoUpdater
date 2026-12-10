unit VittixAutoUpdater.Types;

{$IFDEF FPC}
  {$mode delphi}
{$ENDIF}

interface

uses
  Classes, SysUtils;

const
  DefaultUserAgent = 'VittixAutoUpdater/1.0';

type
  // ================================
  // Version record with strong parsing
  // ================================
  TAppVersion = record
  public
    Major: Word;
    Minor: Word;
    Patch: Word;
    Build: Word;

    class operator Equal(const L, R: TAppVersion): Boolean;
    class operator NotEqual(const L, R: TAppVersion): Boolean;
    class operator GreaterThan(const L, R: TAppVersion): Boolean;
    class operator GreaterThanOrEqual(const L, R: TAppVersion): Boolean;
    class operator LessThan(const L, R: TAppVersion): Boolean;
    class operator LessThanOrEqual(const L, R: TAppVersion): Boolean;

    constructor Create(const VersionStr: string); overload;
{$IFDEF MSWINDOWS}
    constructor CreateFromFile(const FileName: string); overload;
{$ENDIF}

    function ToString: string;
    function IsValid: Boolean;
    function IsZero: Boolean;

    class function TryParse(
      const VersionStr: string;
      out Version: TAppVersion): Boolean; static;
  end;

  // ================================
  // Update state machine
  // ================================
  TUpdateState = (
    usIdle,
    usChecking,
    usAvailable,
    usDownloading,
    usVerifying,
    usExtracting,
    usApplying,
    usReady,
    usComplete,
    usFailed,
    usCancelled
  );

  // ================================
  // Severity levels
  // ================================
  TUpdateSeverity = (
    sevOptional,
    sevRecommended,
    sevCritical
  );

  // ================================
  // Manifest model (safer + clearer)
  // ================================
  TUpdateManifest = record
    AppName: string;
    Version: TAppVersion;
    DownloadUrl: string;
    ReleaseNotes: string;
    FileSize: Int64;
    Checksum: string;        // sha256:<hash>
    MinVersion: TAppVersion; // optional
    ReleaseDate: TDateTime;
    Severity: TUpdateSeverity;
    IssuedAt: TDateTime;          // signed UTC issuance timestamp

    function IsValid: Boolean;
    function HasMinVersion: Boolean;
    class function Empty: TUpdateManifest; static;
  end;

  // ================================
  // Events
  // ================================
  TDownloadProgressEvent =
    procedure(
      Sender: TObject;
      BytesReceived,
      TotalBytes: Int64;
      var Cancel: Boolean) of object;

  TUpdateStateEvent =
    procedure(
      Sender: TObject;
      NewState: TUpdateState;
      const StatusMessage: string) of object;

  TSecurityWarningEvent = procedure(Sender: TObject;
    const WarningMessage: string) of object;

  // ================================
  // Update result
  // ================================
  TUpdateCheckResult = (
    ucrUpdateAvailable,
    ucrNoUpdateAvailable,
    ucrError
  );

  // ================================
  // Apply helper outcome, reported on the next start
  // ================================
  TApplyOutcome = (
    aoApplied,        // all files were replaced
    aoNotApplied,     // nothing was changed (for example, the app did not exit)
    aoRolledBack,     // a copy failed and the previous files were restored
    aoRestoreFailed,  // a copy failed and restoring the previous files failed
    aoInterrupted     // the helper stopped (killed, power loss) before finishing
  );

  TApplyResult = record
    Outcome: TApplyOutcome;
    TargetVersion: string;
    // Set for aoRestoreFailed and aoInterrupted: the staging directory that
    // keeps the backup.
    RecoveryPath: string;
  end;

  TUpdateCheckCallback = reference to procedure(
    Result: TUpdateCheckResult;
    const Manifest: TUpdateManifest;
    const ErrorMessage: string);

  // ================================
  // Configuration (safer defaults)
  // ================================
  TUpdaterConfig = record
    AppName: string;
    ManifestUrls: TArray<string>;
    CheckInterval: Integer;      // hours
    AutoDownload: Boolean;
    AutoInstall: Boolean;
    AllowDowngrade: Boolean;
    TempFolder: string;
    ConnectionTimeout: Integer;  // seconds
    MaxRetries: Integer;
    MaxManifestAgeDays: Integer;
    UserAgent: string;

    // Security options
    RequireChecksum: Boolean;    // reject any manifest with no checksum
    RequireHttps: Boolean;       // reject plaintext HTTP and redirects
    VerifyManifestSignature: Boolean;
    VerifyAuthenticode: Boolean;
    // With VerifyAuthenticode, also check the signing chain for revoked
    // certificates. Clients that cannot reach the CA revocation servers then
    // refuse updates, so this is off by default.
    CheckAuthenticodeRevocation: Boolean;
    PinnedPublisherThumbprints: TArray<string>; // SHA-256 cert thumbprints
    ManifestPublicKey: string;   // ECDSA P-256 X||Y, hex encoded
    ManifestTrustedPublicKeys: TArray<string>; // provisioned ECDSA P-256 X||Y keys
    AllowInsecureUnsignedManifests: Boolean; // explicit migration-only escape hatch
    PreserveFiles: TArray<string>;

    // ZIP extraction resource limits. Zero or negative values are rejected.
    MaxArchiveBytes: Int64;
    MaxArchiveEntryCount: Integer;
    MaxArchiveTotalUncompressedBytes: Int64;
    MaxArchiveSingleEntryBytes: Int64;
    MaxArchivePathDepth: Integer;
    MaxArchivePathLength: Integer;
    MaxArchiveExpansionRatio: Integer;

    class function Default: TUpdaterConfig; static;
  end;

  // ================================
  // Exceptions (clear hierarchy)
  // ================================
  EUpdaterException = class(Exception);
  ENetworkException = class(EUpdaterException);
  ENetworkFatalException = class(ENetworkException);
  EFileSystemException = class(EUpdaterException);
  EVersionException = class(EUpdaterException);

// Helper procedure for version string parsing
procedure ParseVersionString(const VersionStr: string; var Parts: TArray<string>);

{$IFDEF MSWINDOWS}
function GetFileVersion(
  const FileName: string;
  out Version: TAppVersion): Boolean;
{$ENDIF}

implementation

{$IFDEF MSWINDOWS}
uses
  Windows;
{$ENDIF}

{ ===================== TAppVersion ===================== }

constructor TAppVersion.Create(const VersionStr: string);
begin
  if not TryParse(VersionStr, Self) then
    raise EVersionException.CreateFmt(
      'Invalid version string: %s', [VersionStr]);
end;

{$IFDEF MSWINDOWS}
constructor TAppVersion.CreateFromFile(const FileName: string);
begin
  FillChar(Self, SizeOf(Self), 0);
  if not GetFileVersion(FileName, Self) then
    raise EVersionException.CreateFmt(
      'Cannot read version from file: %s', [FileName]);
end;
{$ENDIF}

class operator TAppVersion.Equal(const L, R: TAppVersion): Boolean;
begin
  Result :=
    (L.Major = R.Major) and
    (L.Minor = R.Minor) and
    (L.Patch = R.Patch) and
    (L.Build = R.Build);
end;

class operator TAppVersion.NotEqual(const L, R: TAppVersion): Boolean;
begin
  Result := not (L = R);
end;

class operator TAppVersion.GreaterThan(
  const L, R: TAppVersion): Boolean;
begin
  if L.Major <> R.Major then Exit(L.Major > R.Major);
  if L.Minor <> R.Minor then Exit(L.Minor > R.Minor);
  if L.Patch <> R.Patch then Exit(L.Patch > R.Patch);
  Result := L.Build > R.Build;
end;

class operator TAppVersion.GreaterThanOrEqual(
  const L, R: TAppVersion): Boolean;
begin
  Result := (L > R) or (L = R);
end;

class operator TAppVersion.LessThan(
  const L, R: TAppVersion): Boolean;
begin
  if L.Major <> R.Major then Exit(L.Major < R.Major);
  if L.Minor <> R.Minor then Exit(L.Minor < R.Minor);
  if L.Patch <> R.Patch then Exit(L.Patch < R.Patch);
  Result := L.Build < R.Build;
end;

class operator TAppVersion.LessThanOrEqual(
  const L, R: TAppVersion): Boolean;
begin
  Result := (L < R) or (L = R);
end;

function TAppVersion.ToString: string;
begin
  Result := Format('%d.%d.%d.%d',
    [Major, Minor, Patch, Build]);
end;

function TAppVersion.IsValid: Boolean;
begin
  Result := not IsZero;
end;

function TAppVersion.IsZero: Boolean;
begin
  Result :=
    (Major = 0) and
    (Minor = 0) and
    (Patch = 0) and
    (Build = 0);
end;

class function TAppVersion.TryParse(
  const VersionStr: string;
  out Version: TAppVersion): Boolean;
var
  Parts: TArray<string>;
  ParsedVersion: TAppVersion;
  PartValue, I: Integer;
  Part: string;
  Digit: Char;
begin
  Result := False;
  FillChar(Version, SizeOf(Version), 0);

  if VersionStr = '' then
    Exit;
  if VersionStr[Length(VersionStr)] = '.' then
    Exit;

  // Split version string by dots - compatible with older Delphi
  SetLength(Parts, 0);
  ParseVersionString(VersionStr, Parts);
  if (Length(Parts) = 0) or (Length(Parts) > 4) then
    Exit;

  FillChar(ParsedVersion, SizeOf(ParsedVersion), 0);
  for I := 0 to High(Parts) do
  begin
    Part := Parts[I];
    for Digit in Part do
      if not CharInSet(Digit, ['0'..'9']) then
        Exit;
    if not TryStrToInt(Part, PartValue) or
       (PartValue < 0) or (PartValue > High(Word)) then
      Exit;
    case I of
      0: ParsedVersion.Major := PartValue;
      1: ParsedVersion.Minor := PartValue;
      2: ParsedVersion.Patch := PartValue;
      3: ParsedVersion.Build := PartValue;
    end;
  end;
  Version := ParsedVersion;
  Result := True;
end;

{$IFDEF MSWINDOWS}
function GetFileVersion(
  const FileName: string;
  out Version: TAppVersion): Boolean;
var
  InfoSize, Handle: DWORD;
  VerBuf: Pointer;
  VerInfo: PVSFixedFileInfo;
  VerSize: DWORD;
begin
  Result := False;
  FillChar(Version, SizeOf(Version), 0);

  InfoSize := GetFileVersionInfoSize(PChar(FileName), Handle);
  if InfoSize = 0 then
    Exit;

  GetMem(VerBuf, InfoSize);
  try
    if GetFileVersionInfo(
         PChar(FileName), Handle, InfoSize, VerBuf) then
    begin
      if VerQueryValue(
           VerBuf, '\', Pointer(VerInfo), VerSize) then
      begin
        Version.Major := HiWord(VerInfo.dwFileVersionMS);
        Version.Minor := LoWord(VerInfo.dwFileVersionMS);
        Version.Patch := HiWord(VerInfo.dwFileVersionLS);
        Version.Build := LoWord(VerInfo.dwFileVersionLS);
        Result := True;
      end;
    end;
  finally
    FreeMem(VerBuf);
  end;
end;
{$ENDIF}

{ ===================== TUpdateManifest ===================== }

function TUpdateManifest.HasMinVersion: Boolean;
begin
  Result := MinVersion.IsValid;
end;

function TUpdateManifest.IsValid: Boolean;
begin
  Result :=
    (Trim(AppName) <> '') and
    Version.IsValid and
    (Trim(DownloadUrl) <> '');
end;

{ ===================== TUpdaterConfig ===================== }

class function TUpdaterConfig.Default: TUpdaterConfig;
begin
  Result.AppName := '';
  SetLength(Result.ManifestUrls, 0);

  Result.CheckInterval := 24;     // daily
  Result.AutoDownload := False;
  Result.AutoInstall := False;
  Result.AllowDowngrade := False;
  Result.TempFolder := '';        // system temp

  Result.ConnectionTimeout := 30; // seconds
  Result.MaxRetries := 3;
  Result.MaxManifestAgeDays := 30;
  Result.UserAgent := DefaultUserAgent;

  Result.RequireChecksum := True;  // fail closed by default
  Result.RequireHttps := True;
  Result.VerifyManifestSignature := True;
  Result.VerifyAuthenticode := False;
  Result.CheckAuthenticodeRevocation := False;
  SetLength(Result.PinnedPublisherThumbprints, 0);
  Result.ManifestPublicKey := '';
  SetLength(Result.ManifestTrustedPublicKeys, 0);
  Result.AllowInsecureUnsignedManifests := False;
  Result.PreserveFiles := nil;
  Result.MaxArchiveBytes := 536870912; // 512 MiB
  Result.MaxArchiveEntryCount := 4096;
  Result.MaxArchiveTotalUncompressedBytes := 1073741824; // 1 GiB
  Result.MaxArchiveSingleEntryBytes := 268435456; // 256 MiB
  Result.MaxArchivePathDepth := 32;
  Result.MaxArchivePathLength := 240;
  Result.MaxArchiveExpansionRatio := 200;
end;

// Helper procedure for parsing version strings (compatibility)
procedure ParseVersionString(const VersionStr: string; var Parts: TArray<string>);
var
  S: string;
  I, StartPos: Integer;
  PartsList: array of string;
  Count: Integer;
begin
  S := VersionStr;
  Count := 0;
  SetLength(PartsList, 10); // Initial capacity

  StartPos := 1;
  for I := 1 to Length(S) do
  begin
    if S[I] = '.' then
    begin
      if Count >= Length(PartsList) then
        SetLength(PartsList, Length(PartsList) * 2);
      PartsList[Count] := Copy(S, StartPos, I - StartPos);
      Inc(Count);
      StartPos := I + 1;
    end;
  end;

  // Add the last part
  if StartPos <= Length(S) then
  begin
    if Count >= Length(PartsList) then
      SetLength(PartsList, Count + 1);
    PartsList[Count] := Copy(S, StartPos, Length(S) - StartPos + 1);
    Inc(Count);
  end;

  // Copy to result array
  SetLength(Parts, Count);
  for I := 0 to Count - 1 do
    Parts[I] := PartsList[I];
end;

class function TUpdateManifest.Empty: TUpdateManifest;
begin
  // Default() releases any strings already held by the destination; FillChar
  // over a record with managed fields would overwrite them and leak them.
  Result := Default(TUpdateManifest);
  Result.Severity := sevOptional;
end;

end.
