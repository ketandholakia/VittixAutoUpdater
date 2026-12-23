unit VittixAutoUpdater.Engine;

{$IFDEF FPC}
  {$mode delphi}
{$ENDIF}

interface

uses
  Classes, SysUtils, SyncObjs, System.Generics.Collections,
  VittixAutoUpdater.Types,
  VittixAutoUpdater.Network;

// Compatibility function for getting temp directory
function GetTempDir: string;

// Compatibility function for file enumeration
procedure GetAllFiles(const Directory: string; Files: TStringList);

// Validates a ZIP entry and returns its canonical destination. Exposed so
// callers and regression tests can verify archive paths without extraction.
function IsSafeZipEntryPath(const DestinationPath, EntryName: string;
  out FullPath: string): Boolean;

// True for the executable code types Windows loads or installs, which must
// carry a valid Authenticode signature when VerifyAuthenticode is enabled.
function RequiresAuthenticodeVerification(const FileName: string): Boolean;
// True when the part of the existing Path below RootDir differs from its long
// form, that is, when it reaches a file through an 8.3 short name. Fails
// closed when the long form cannot be determined.
function UsesShortNameAlias(const RootDir, Path: string): Boolean;
function VerifyAuthenticodeFile(const FileName: string): Boolean;
// With CheckRevocation, every certificate below the root must be confirmed
// not revoked; an unreachable revocation server fails verification.
function VerifyAuthenticodeFilePinned(const FileName: string;
  const PinnedThumbprints: TArray<string>;
  CheckRevocation: Boolean = False): Boolean;
// The WINTRUST_DATA revocation settings VerifyAuthenticodeFilePinned uses.
procedure GetAuthenticodeRevocationFlags(CheckRevocation: Boolean;
  out RevocationChecks, ProviderFlags: Cardinal);
function TryGetAuthenticodeThumbprint(const FileName: string;
  out Thumbprint: string): Boolean;
function IsThumbprintPinned(const Thumbprint: string;
  const PinnedThumbprints: TArray<string>): Boolean;
function IsVersionAllowed(const CurrentVersion, AvailableVersion: TAppVersion;
  AllowDowngrade: Boolean): Boolean;
function IsManifestRollbackAllowed(const CandidateVersion: TAppVersion;
  CandidateIssuedAt: Int64; const CandidateChecksum, StoredState: string;
  out ErrorMessage: string; LegacyCandidateIssuedAt: Int64 = -1): Boolean;
function RollbackExecutable(const CurrentExe: string): Boolean;
function BuildBatchCopyCommand(const SourcePath, DestinationPath: string): string;
// When WaitProcessId is nonzero, the script waits up to WaitTimeoutSeconds
// for that process to exit before it renames or copies any file. Windows lets
// a running executable be renamed, so the rename alone does not prove exit.
// When ResultKey is set, the script records its outcome under
// HKEY_CURRENT_USER\ResultKey before it restarts the application. Read it
// with ReadApplyResult.
function BuildApplyScript(const AppExe, SourcePath, AppDir: string;
  const PayloadFiles, PreserveFiles: TArray<string>;
  WaitProcessId: Cardinal = 0;
  WaitTimeoutSeconds: Integer = 120;
  const ResultKey: string = '';
  const TargetVersion: string = ''): string;
const
  ApplyHelperExitTimeoutSeconds = 120;
  // Longer than the helper's exit wait, rename retries, and file copies.
  InterruptedApplyGraceSeconds = 15 * 60;

function ApplyResultKeyName(const ExePath: string): string;
// An aoInterrupted marker younger than InterruptedGraceSeconds may belong to a
// helper that is still running, for example when the application was started
// by hand during the update. It is then neither returned nor deleted.
function ReadApplyResult(const KeyName: string; out ApplyResult: TApplyResult;
  DeleteAfterRead: Boolean;
  InterruptedGraceSeconds: Integer = InterruptedApplyGraceSeconds): Boolean;
procedure DeleteApplyResult(const KeyName: string);
function ApplyResultMessage(const ApplyResult: TApplyResult): string;
// The folder the apply helper creates to hold the per-installation lock, or
// '' where there is no helper.
function ApplyLockDirectory(const AppExe: string): string;
// Removes the lock folder when it is at least MaxAgeSeconds old, which means
// its helper died without releasing it. A live helper holds the lock for far
// less than StaleApplyLockSeconds. Returns True when a lock was removed.
function ClearStaleApplyLock(const AppExe: string;
  MaxAgeSeconds: Integer): Boolean;

const
  StaleApplyLockSeconds = InterruptedApplyGraceSeconds;
  StaleStagingAgeSeconds = 7 * 24 * 60 * 60;
  UnsupportedUncInstall = 'Updates from UNC or extended Windows paths are not supported. Use a writable local installation.';
  UnsupportedNetworkInstall = 'Updates from network drives are not supported. Install under %LOCALAPPDATA%\Programs\<AppName>.';

type
  TInstallDriveTypeLookup = function(const RootPath: string): Cardinal;

function CheckInstallLocation(const ExePath: string; out ErrorMessage: string): Boolean; overload;
{$IFDEF VITTIX_TEST_LOOPBACK}
function CheckInstallLocation(const ExePath: string; out ErrorMessage: string;
  DriveTypeLookup: TInstallDriveTypeLookup): Boolean; overload;
{$ENDIF}

{$IFDEF VITTIX_TEST_REGISTRY}
procedure SetRollbackRegistryTestScope(const KeyName: string);
procedure SetRollbackRegistryTestAccessFailure(Value: Boolean);
function RollbackFloorMutexNameForTests(const KeyName: string): string;
procedure SetRollbackFloorLockTimeoutForTests(TimeoutMs: Cardinal);
{$ENDIF}

type
  TUpdateEngine = class
  private
    FConfig: TUpdaterConfig;
{$IFDEF VITTIX_TEST_LOOPBACK}
    FInstallDriveTypeForTests: TInstallDriveTypeLookup;
{$ENDIF}
    FNetwork: TUpdateNetworkManager;
    FCurrentVersion: TAppVersion;
    FHasCurrentVersion: Boolean;
    FState: TUpdateState;
    FStatusMessage: string;
    FDownloadedFile: string;
    FDownloadedVersion: TAppVersion;
    FExtractPath: string;
    FStagingPath: string;
    FStagingBase: string;
    FLastManifest: TUpdateManifest;
    FCancelRequested: Integer;
    FWorkerActive: Boolean;
    FResetPending: Boolean;
    FSynchronizeEvents: Boolean;
    FQueuedEvents: TQueue<TThreadProcedure>;
    FStateLock: TCriticalSection;
    FCheckOperationGeneration: Int64;
    FRestartAfterInstall: Boolean;
    FOnRestartRequired: TNotifyEvent;
    FOnSecurityWarning: TSecurityWarningEvent;
    FCheckThread: TThread;

    FOnStateChange: TUpdateStateEvent;
    FOnDownloadProgress: TDownloadProgressEvent;
{$IFDEF VITTIX_TEST_LOOPBACK}
    FBeforeManifestFetchForTests: TNotifyEvent;
    FOnZipProgressForTests: TNotifyEvent;
    FOnZipOutputForTests: TNotifyEvent;
    FOnZipBeforeCreateForTests: TNotifyEvent;
    FOnZipEntryCompleteForTests: TNotifyEvent;
    FOnZipBeforeCompleteForTests: TNotifyEvent;
{$ENDIF}

    function CancelRequested: Boolean;
    procedure PrepareCancellation;
    function CancelLocked: Boolean;
    procedure FinishWorker;
    procedure CompleteResetLocked;
    procedure QueueEvent(const Action: TThreadProcedure);
    procedure DispatchQueuedEvent;
    procedure NotifyState(NewState: TUpdateState; const StatusMsg: string);
    procedure NotifyProgress(Sender: TObject; BytesRead, TotalBytes: Int64;
      var Abort: Boolean);
    procedure SetState(NewState: TUpdateState; const StatusMsg: string);
    procedure SetConfig(const Value: TUpdaterConfig);
    function GetStatusMessage: string;
    procedure ReadCurrentVersion(const FileName: string);
    procedure SetCurrentVersion(const Value: TAppVersion);
    procedure QueueCheckCompletion(OperationGeneration: Int64;
      const Action: TThreadProcedure);
    function CheckRunningInstallLocation(out ErrorMessage: string): Boolean;
    function GetTempZipFile: string;
    function GetTempExtractPath: string;
    procedure CleanupTempFiles;

    function ExtractUpdate(const ZipFile, DestPath: string; out ErrorMessage: string): Boolean;

{$IFDEF MSWINDOWS}
    function ApplyUpdateWindows(const SourcePath: string): Boolean;
{$ENDIF}

    function IsSafeToApply: Boolean;
    function GetOnLog: TNetworkLogEvent;
    procedure SetOnLog(const Value: TNetworkLogEvent);
    procedure SetOnSecurityWarning(const Value: TSecurityWarningEvent);

  public
    constructor Create(const Config: TUpdaterConfig);
    destructor Destroy; override;

    procedure CheckForUpdate(Callback: TUpdateCheckCallback);
    function DownloadUpdate(const Manifest: TUpdateManifest): Boolean; overload;
    function DownloadUpdate(const Manifest: TUpdateManifest;
      out ErrorMessage: string): Boolean; overload;
    function ApplyUpdate: Boolean; overload;
    function ApplyUpdate(out ErrorMessage: string): Boolean; overload;

    // Reads and clears the outcome the apply helper recorded for this
    // installation. Call it once at startup; returns False if there is none.
    function TakePreviousApplyResult(out ApplyResult: TApplyResult): Boolean;
    // Removes staging directories left by interrupted updates that are older
    // than StaleStagingAgeSeconds. The constructor calls it once.
    function CleanupStaleStaging: Integer;

    procedure Cancel;
    function Rollback: Boolean;
    procedure Reset;
    procedure ReportSecurityWarnings;

{$IFDEF VITTIX_TEST_LOOPBACK}
    procedure EnableLoopbackHttpForTests;
    property InstallDriveTypeForTests: TInstallDriveTypeLookup
      read FInstallDriveTypeForTests write FInstallDriveTypeForTests;
    procedure SetCurrentVersionFromFileForTests(const FileName: string);
    function WaitForCheckWorkerForTests(Timeout: Cardinal): Boolean;
    function ExtractArchiveForTests(const ZipFile, DestPath: string): Boolean;
    function ExtractDownloadedPackageForTests(out ExtractedPath: string): Boolean;
    function ApplyArchiveForTests(const ZipFile: string;
      out OperationStagingPath: string): Boolean;
    property BeforeManifestFetchForTests: TNotifyEvent
      read FBeforeManifestFetchForTests write FBeforeManifestFetchForTests;
    property OnZipProgressForTests: TNotifyEvent read FOnZipProgressForTests
      write FOnZipProgressForTests;
    property OnZipOutputForTests: TNotifyEvent read FOnZipOutputForTests
      write FOnZipOutputForTests;
    property OnZipBeforeCreateForTests: TNotifyEvent
      read FOnZipBeforeCreateForTests write FOnZipBeforeCreateForTests;
    property OnZipEntryCompleteForTests: TNotifyEvent
      read FOnZipEntryCompleteForTests write FOnZipEntryCompleteForTests;
    property OnZipBeforeCompleteForTests: TNotifyEvent
      read FOnZipBeforeCompleteForTests write FOnZipBeforeCompleteForTests;
{$ENDIF}

    property CurrentVersion: TAppVersion read FCurrentVersion write SetCurrentVersion;
    property State: TUpdateState read FState;
    /// <summary>Text of the latest state change, for example the failure reason.</summary>
    property StatusMessage: string read GetStatusMessage;
    property Config: TUpdaterConfig read FConfig write SetConfig;
    property LastManifest: TUpdateManifest read FLastManifest;

    // On Windows, request host shutdown after the helper has been started.
    // Assign OnRestartRequired to control the host-specific shutdown behavior.
    property RestartAfterInstall: Boolean
      read FRestartAfterInstall write FRestartAfterInstall;
    property OnRestartRequired: TNotifyEvent
      read FOnRestartRequired write FOnRestartRequired;
    property OnLog: TNetworkLogEvent read GetOnLog write SetOnLog;
    property OnSecurityWarning: TSecurityWarningEvent
      read FOnSecurityWarning write SetOnSecurityWarning;

    property SynchronizeEvents: Boolean read FSynchronizeEvents write FSynchronizeEvents;
    property OnStateChange: TUpdateStateEvent
      read FOnStateChange write FOnStateChange;

    property OnDownloadProgress: TDownloadProgressEvent
      read FOnDownloadProgress write FOnDownloadProgress;
  end;

implementation

uses
{$IFDEF MSWINDOWS}
  Windows, ShellAPI, Forms, System.Hash, System.Win.Registry,
{$ENDIF}
  System.Zip, System.ZLib, System.IOUtils, System.Types, System.StrUtils, System.DateUtils,
  System.Generics.Defaults,
  VittixAutoUpdater.Staging;

type
  TZipCancellationObserver = class
  private
    FEngine: TUpdateEngine;
  public
    constructor Create(AEngine: TUpdateEngine);
    procedure OnProgress(Sender: TObject; FileName: string; Header: TZipHeader;
      Position: Int64);
  end;

constructor TZipCancellationObserver.Create(AEngine: TUpdateEngine);
begin
  inherited Create;
  FEngine := AEngine;
end;

procedure TZipCancellationObserver.OnProgress(Sender: TObject; FileName: string;
  Header: TZipHeader; Position: Int64);
var
  CancelRequested: Boolean;
begin
{$IFDEF VITTIX_TEST_LOOPBACK}
  if Assigned(FEngine.FOnZipProgressForTests) then
    FEngine.FOnZipProgressForTests(FEngine);
{$ENDIF}
  FEngine.FStateLock.Acquire;
  try
    CancelRequested := FEngine.CancelRequested;
  finally
    FEngine.FStateLock.Release;
  end;
  if CancelRequested then
    raise EAbort.Create('ZIP extraction cancelled');
end;

var
  GRollbackFloorLockTimeoutMs: Cardinal = 10000;

{$IFDEF VITTIX_TEST_REGISTRY}
var
  GRollbackRegistryTestScope: string;
  GRollbackRegistryTestAccessFailure: Boolean;

procedure SetRollbackRegistryTestScope(const KeyName: string);
begin
  GRollbackRegistryTestScope := KeyName;
end;

{$IFDEF MSWINDOWS}
function RollbackFloorMutexName(const KeyName: string): string; forward;

function RollbackFloorMutexNameForTests(const KeyName: string): string;
begin
  Result := RollbackFloorMutexName(KeyName);
end;
{$ENDIF}

procedure SetRollbackFloorLockTimeoutForTests(TimeoutMs: Cardinal);
begin
  GRollbackFloorLockTimeoutMs := TimeoutMs;
end;
{$ENDIF}

procedure PreflightZipArchive(const FileName: string; MaxArchiveBytes: Int64;
  MaxEntryCount: Integer; out EntryCount: Integer);
const
  EOCD_SIGNATURE = $06054B50;
  CENTRAL_SIGNATURE = $02014B50;
  LOCAL_SIGNATURE = $04034B50;
  DESCRIPTOR_SIGNATURE = $08074B50;
  MAX_EOCD_TAIL = 65557;
  MAX_CENTRAL_DIRECTORY_BYTES = 16 * 1024 * 1024;
  MAX_RAW_NAME_BYTES = 1024;
type
  TRange = record
    First: UInt64;
    Last: UInt64;
  end;
var
  Stream: TFileStream;
  Tail: TBytes;
  TailStart, EocdPosition, CentralOffset, CentralSize, CentralEnd: UInt64;
  EntryCount64, EntryOnDisk: UInt64;
  EocdIndex, I, J, NameLength, ExtraLength, CommentLength, TailLength: Integer;
  CentralFixed: array[0..45] of Byte;
  LocalFixed: array[0..29] of Byte;
  DescriptorBytes: array[0..15] of Byte;
  CentralName, LocalName, ExtraData: TBytes;
  CentralPosition, LocalOffset, DataStart, DataEnd, RangeEnd, LocalRegionBytes: UInt64;
  Flags, MethodId, Crc, CompressedSize, UncompressedSize: UInt32;
  LocalFlags, LocalMethod, LocalCrc, LocalCompressed, LocalUncompressed: UInt32;
  Ranges: TArray<TRange>;
  FoundEOCD, HasDescriptor: Boolean;

  function U16(Buffer: PByte; Offset: Integer): UInt32; inline;
  var
    P: PByte;
  begin
    P := Buffer;
    Result := UInt32(P[Offset]) or (UInt32(P[Offset + 1]) shl 8);
  end;

  function U32(Buffer: PByte; Offset: Integer): UInt32; inline;
  var
    P: PByte;
  begin
    P := Buffer;
    Result := UInt32(P[Offset]) or (UInt32(P[Offset + 1]) shl 8) or
      (UInt32(P[Offset + 2]) shl 16) or (UInt32(P[Offset + 3]) shl 24);
  end;

  procedure ReadAt(Offset: UInt64; var Buffer; Count: Integer);
  begin
    if (Offset > UInt64(Stream.Size)) or
       (UInt64(Count) > UInt64(Stream.Size) - Offset) then
      raise EFileSystemException.Create('ZIP structure extends beyond the archive');
    Stream.Position := Int64(Offset);
    Stream.ReadBuffer(Buffer, Count);
  end;

  procedure RejectZip64;
  begin
    raise EFileSystemException.Create(
      'ZIP64 archives are outside the bounded update archive format');
  end;

begin
  EntryCount := 0;
  Stream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
  try
    if (MaxArchiveBytes <= 0) or (Stream.Size <= 0) or
       (UInt64(Stream.Size) > UInt64(MaxArchiveBytes)) then
      raise EFileSystemException.Create('ZIP archive size limit exceeded');
    if Stream.Size > MAX_EOCD_TAIL then
      TailLength := MAX_EOCD_TAIL
    else
      TailLength := Integer(Stream.Size);
    SetLength(Tail, TailLength);
    TailStart := UInt64(Stream.Size - Length(Tail));
    Stream.Position := Int64(TailStart);
    Stream.ReadBuffer(Tail[0], Length(Tail));
    FoundEOCD := False;
    EocdIndex := Length(Tail) - 22;
    while EocdIndex >= 0 do
    begin
      if (U32(@Tail[0], EocdIndex) = EOCD_SIGNATURE) and
         (UInt64(EocdIndex) + 22 + U16(@Tail[0], EocdIndex + 20) = UInt64(Length(Tail))) then
      begin
        FoundEOCD := True;
        Break;
      end;
      Dec(EocdIndex);
    end;
    if not FoundEOCD then
      raise EFileSystemException.Create('ZIP End of Central Directory is missing or truncated');
    EocdPosition := TailStart + UInt64(EocdIndex);
    if (U16(@Tail[0], EocdIndex + 4) <> 0) or
       (U16(@Tail[0], EocdIndex + 6) <> 0) or
       (U16(@Tail[0], EocdIndex + 8) <> U16(@Tail[0], EocdIndex + 10)) then
      raise EFileSystemException.Create('Multi-disk ZIP archives are unsupported');
    EntryOnDisk := U16(@Tail[0], EocdIndex + 8);
    EntryCount64 := U16(@Tail[0], EocdIndex + 10);
    CentralSize := U32(@Tail[0], EocdIndex + 12);
    CentralOffset := U32(@Tail[0], EocdIndex + 16);
    if (EntryOnDisk = $FFFF) or (EntryCount64 = $FFFF) or
       (CentralSize = $FFFFFFFF) or (CentralOffset = $FFFFFFFF) then
      RejectZip64;
    if (EntryCount64 = 0) or (MaxEntryCount <= 0) or
       (EntryCount64 > UInt64(MaxEntryCount)) then
      raise EFileSystemException.Create('ZIP archive entry-count limit exceeded');
    if (CentralSize > MAX_CENTRAL_DIRECTORY_BYTES) or
       (CentralOffset > EocdPosition) or
       (CentralSize > EocdPosition - CentralOffset) then
      raise EFileSystemException.Create('ZIP central directory is outside its bounded region');
    CentralEnd := CentralOffset + CentralSize;
    CentralPosition := CentralOffset;
    SetLength(Ranges, Integer(EntryCount64));
    LocalRegionBytes := 0;

    for I := 0 to Integer(EntryCount64) - 1 do
    begin
      ReadAt(CentralPosition, CentralFixed, SizeOf(CentralFixed));
      if U32(@CentralFixed[0], 0) <> CENTRAL_SIGNATURE then
        raise EFileSystemException.Create('Malformed ZIP central-directory header');
      Flags := U16(@CentralFixed[0], 8);
      MethodId := U16(@CentralFixed[0], 10);
      Crc := U32(@CentralFixed[0], 16);
      CompressedSize := U32(@CentralFixed[0], 20);
      UncompressedSize := U32(@CentralFixed[0], 24);
      NameLength := U16(@CentralFixed[0], 28);
      ExtraLength := U16(@CentralFixed[0], 30);
      CommentLength := U16(@CentralFixed[0], 32);
      LocalOffset := U32(@CentralFixed[0], 42);
      if (U16(@CentralFixed[0], 34) <> 0) or
         (CompressedSize = $FFFFFFFF) or (UncompressedSize = $FFFFFFFF) or
         (LocalOffset = $FFFFFFFF) then
        RejectZip64;
      if (NameLength = 0) or (NameLength > MAX_RAW_NAME_BYTES) then
        raise EFileSystemException.Create('ZIP raw entry name length is invalid');
      if CentralPosition + 46 + UInt64(NameLength) + UInt64(ExtraLength) +
         UInt64(CommentLength) > CentralEnd then
        raise EFileSystemException.Create('ZIP central-directory record is truncated');
      SetLength(CentralName, NameLength);
      Stream.Position := Int64(CentralPosition + 46);
      Stream.ReadBuffer(CentralName[0], NameLength);
      SetLength(ExtraData, ExtraLength);
      if ExtraLength > 0 then
        Stream.ReadBuffer(ExtraData[0], ExtraLength);
      // ZIP64 extra data is rejected even when the legacy fields are not sentinels.
      J := 0;
      while J + 4 <= Length(ExtraData) do
      begin
        if (U16(@ExtraData[0], J) = 1) then
          RejectZip64;
        Inc(J, 4 + Integer(U16(@ExtraData[0], J + 2)));
      end;
      if J <> Length(ExtraData) then
        raise EFileSystemException.Create('Malformed ZIP extra field');

      if (LocalOffset > CentralOffset) or
         (UInt64(SizeOf(LocalFixed)) > CentralOffset - LocalOffset) then
        raise EFileSystemException.Create('ZIP local header offset is invalid');
      ReadAt(LocalOffset, LocalFixed, SizeOf(LocalFixed));
      if U32(@LocalFixed[0], 0) <> LOCAL_SIGNATURE then
        raise EFileSystemException.Create('ZIP local file header is missing');
      LocalFlags := U16(@LocalFixed[0], 6);
      LocalMethod := U16(@LocalFixed[0], 8);
      LocalCrc := U32(@LocalFixed[0], 14);
      LocalCompressed := U32(@LocalFixed[0], 18);
      LocalUncompressed := U32(@LocalFixed[0], 22);
      if (LocalFlags <> Flags) or (LocalMethod <> MethodId) then
        raise EFileSystemException.Create('ZIP local and central headers disagree');
      if (MethodId = 0) and (CompressedSize <> UncompressedSize) then
        raise EFileSystemException.Create('Stored ZIP entries must have matching compressed and expanded sizes');
      if (LocalCompressed = $FFFFFFFF) or (LocalUncompressed = $FFFFFFFF) then
        RejectZip64;
      NameLength := U16(@LocalFixed[0], 26);
      ExtraLength := U16(@LocalFixed[0], 28);
      if (NameLength = 0) or (NameLength > MAX_RAW_NAME_BYTES) then
        raise EFileSystemException.Create('ZIP local filename length is invalid');
      DataStart := LocalOffset + 30 + UInt64(NameLength) + UInt64(ExtraLength);
      if (DataStart > CentralOffset) or
         (UInt64(CompressedSize) > CentralOffset - DataStart) then
        raise EFileSystemException.Create('ZIP compressed data overlaps the central directory');
      DataEnd := DataStart + CompressedSize;
      if NameLength <> Length(CentralName) then
        raise EFileSystemException.Create('ZIP local and central filenames disagree');
      SetLength(LocalName, NameLength);
      Stream.Position := Int64(LocalOffset + 30);
      Stream.ReadBuffer(LocalName[0], NameLength);
      if not CompareMem(@LocalName[0], @CentralName[0], NameLength) then
        raise EFileSystemException.Create('ZIP local and central filenames disagree');
      SetLength(ExtraData, ExtraLength);
      if ExtraLength > 0 then
      begin
        Stream.ReadBuffer(ExtraData[0], ExtraLength);
        J := 0;
        while J + 4 <= Length(ExtraData) do
        begin
          if U16(@ExtraData[0], J) = 1 then
            RejectZip64;
          Inc(J, 4 + Integer(U16(@ExtraData[0], J + 2)));
        end;
        if J <> Length(ExtraData) then
          raise EFileSystemException.Create('Malformed ZIP local extra field');
      end;
      HasDescriptor := (Flags and (1 shl 3)) <> 0;
      if HasDescriptor then
      begin
        if not ((LocalCrc = 0) or (LocalCrc = Crc)) or
           not ((LocalCompressed = 0) or (LocalCompressed = CompressedSize)) or
           not ((LocalUncompressed = 0) or (LocalUncompressed = UncompressedSize)) then
          raise EFileSystemException.Create('ZIP descriptor local metadata is inconsistent');
        if DataEnd + 12 > CentralOffset then
          raise EFileSystemException.Create('ZIP data descriptor is truncated');
        ReadAt(DataEnd, DescriptorBytes, 4);
        if U32(@DescriptorBytes[0], 0) = DESCRIPTOR_SIGNATURE then
        begin
          if DataEnd + 16 > CentralOffset then
            raise EFileSystemException.Create('ZIP signed data descriptor is truncated');
          ReadAt(DataEnd, DescriptorBytes, 16);
          if (U32(@DescriptorBytes[0], 4) <> Crc) or
             (U32(@DescriptorBytes[0], 8) <> CompressedSize) or
             (U32(@DescriptorBytes[0], 12) <> UncompressedSize) then
            raise EFileSystemException.Create('ZIP data descriptor does not match central metadata');
          RangeEnd := DataEnd + 16;
        end
        else
        begin
          ReadAt(DataEnd, DescriptorBytes, 12);
          if (U32(@DescriptorBytes[0], 0) <> Crc) or
             (U32(@DescriptorBytes[0], 4) <> CompressedSize) or
             (U32(@DescriptorBytes[0], 8) <> UncompressedSize) then
            raise EFileSystemException.Create('ZIP data descriptor does not match central metadata');
          RangeEnd := DataEnd + 12;
        end;
      end
      else
      begin
        if (LocalCrc <> Crc) or (LocalCompressed <> CompressedSize) or
           (LocalUncompressed <> UncompressedSize) then
          raise EFileSystemException.Create('ZIP local and central sizes or CRC disagree');
        RangeEnd := DataEnd;
      end;
      Ranges[I].First := LocalOffset;
      Ranges[I].Last := RangeEnd;
      if (RangeEnd < LocalOffset) or
         (LocalRegionBytes > High(UInt64) - (RangeEnd - LocalOffset)) then
        raise EFileSystemException.Create('ZIP local data region size overflow');
      Inc(LocalRegionBytes, RangeEnd - LocalOffset);
      for J := 0 to I - 1 do
        if (Ranges[I].First < Ranges[J].Last) and
           (Ranges[J].First < Ranges[I].Last) then
          raise EFileSystemException.Create('ZIP entries overlap in the local data region');
      CentralPosition := CentralPosition + 46 + UInt64(U16(@CentralFixed[0], 28)) +
        UInt64(U16(@CentralFixed[0], 30)) + UInt64(U16(@CentralFixed[0], 32));
    end;
    if CentralPosition <> CentralEnd then
      raise EFileSystemException.Create('ZIP central-directory size or entry count is inconsistent');
    // The updater accepts the compact ZIP layout emitted by its supported
    // package generators. Reject unowned bytes (including truncated deflate
    // tails) and self-extracting prefixes in the local-record region.
    if LocalRegionBytes <> CentralOffset then
      raise EFileSystemException.Create('ZIP local-record region contains unaccounted bytes');
    EntryCount := Integer(EntryCount64);
  finally
    Stream.Free;
  end;
end;

{$IFDEF VITTIX_TEST_REGISTRY}
procedure SetRollbackRegistryTestAccessFailure(Value: Boolean);
begin
  GRollbackRegistryTestAccessFailure := Value;
end;
{$ENDIF}

{$IFDEF MSWINDOWS}
function ConvertStringSecurityDescriptorToSecurityDescriptorW(
  StringSecurityDescriptor: PWideChar; StringSDRevision: DWORD;
  var SecurityDescriptor: Pointer; SecurityDescriptorSize: PULONG): BOOL;
  stdcall; external 'advapi32.dll'
  name 'ConvertStringSecurityDescriptorToSecurityDescriptorW';
function CryptQueryObject(ObjectType: DWORD; ObjectData: Pointer;
  ExpectedContentTypeFlags, ExpectedFormatTypeFlags, Flags: DWORD;
  MsgAndCertEncodingType, ContentType, FormatType: PDWORD;
  CertStore: PHCERTSTORE; Msg: Pointer; Context: PPointer): BOOL;
  stdcall; external 'crypt32.dll' name 'CryptQueryObject';
function CryptMsgGetParam(Msg: HCRYPTMSG; ParamType, Index: DWORD;
  Data: Pointer; DataSize: PDWORD): BOOL; stdcall;
  external 'crypt32.dll' name 'CryptMsgGetParam';
function CertFindCertificateInStore(CertStore: HCERTSTORE;
  CertEncodingType, Flags, FindType: DWORD; FindPara: Pointer;
  PreviousContext: PCCERT_CONTEXT): PCCERT_CONTEXT; stdcall;
  external 'crypt32.dll' name 'CertFindCertificateInStore';
function CertGetCertificateContextProperty(CertContext: PCCERT_CONTEXT;
  PropId: DWORD; Data: Pointer; DataSize: PDWORD): BOOL; stdcall;
  external 'crypt32.dll' name 'CertGetCertificateContextProperty';
function CertFreeCertificateContext(CertContext: PCCERT_CONTEXT): BOOL;
  stdcall; external 'crypt32.dll' name 'CertFreeCertificateContext';
function CertCloseStore(CertStore: HCERTSTORE; Flags: DWORD): BOOL;
  stdcall; external 'crypt32.dll' name 'CertCloseStore';
function CryptMsgClose(Msg: HCRYPTMSG): BOOL; stdcall;
  external 'crypt32.dll' name 'CryptMsgClose';

function TryGetAuthenticodeThumbprint(const FileName: string;
  out Thumbprint: string): Boolean;
var
  CertStore: HCERTSTORE;
  Msg: HCRYPTMSG;
  EncodingType, ContentType, FormatType, DataSize: DWORD;
  SignerBuffer: Pointer;
  SignerInfo: PCMSG_SIGNER_INFO;
  CertInfo: CERT_INFO;
  CertContext: PCCERT_CONTEXT;
  HashBytes: TBytes;
begin
  Result := False;
  Thumbprint := '';
  CertStore := nil;
  Msg := nil;
  SignerBuffer := nil;
  CertContext := nil;
  if not CryptQueryObject(1, PWideChar(FileName), 1 shl 10, 1 shl 1, 0,
    @EncodingType, @ContentType, @FormatType, @CertStore, @Msg, nil) then
    Exit;
  try
    DataSize := 0;
    if not CryptMsgGetParam(Msg, 6, 0, nil, @DataSize) or (DataSize = 0) then
      Exit;
    GetMem(SignerBuffer, DataSize);
    if not CryptMsgGetParam(Msg, 6, 0, SignerBuffer, @DataSize) then
      Exit;
    SignerInfo := PCMSG_SIGNER_INFO(SignerBuffer);
    FillChar(CertInfo, SizeOf(CertInfo), 0);
    CertInfo.Issuer := SignerInfo.Issuer;
    CertInfo.SerialNumber := SignerInfo.SerialNumber;
    CertContext := CertFindCertificateInStore(CertStore,
      $00010001, 0, $000B0000, @CertInfo, nil);
    if not Assigned(CertContext) then
      Exit;
    DataSize := 0;
    if not CertGetCertificateContextProperty(CertContext, 107, nil,
      @DataSize) or (DataSize = 0) then
      Exit;
    SetLength(HashBytes, DataSize);
    if not CertGetCertificateContextProperty(CertContext, 107,
      @HashBytes[0], @DataSize) then
      Exit;
    SetLength(HashBytes, DataSize);
    Thumbprint := BytesToHex(HashBytes);
    Result := True;
  finally
    if Assigned(CertContext) then
      CertFreeCertificateContext(CertContext);
    if Assigned(SignerBuffer) then
      FreeMem(SignerBuffer);
    if Assigned(Msg) then
      CryptMsgClose(Msg);
    if Assigned(CertStore) then
      CertCloseStore(CertStore, 0);
  end;
end;

{$ENDIF}

{$IFNDEF MSWINDOWS}
function TryGetAuthenticodeThumbprint(const FileName: string;
  out Thumbprint: string): Boolean;
begin
  Thumbprint := '';
  Result := False;
end;
{$ENDIF}

function IsVersionAllowed(const CurrentVersion, AvailableVersion: TAppVersion;
  AllowDowngrade: Boolean): Boolean;
begin
  Result := (AvailableVersion > CurrentVersion) or AllowDowngrade;
end;

function IsManifestRollbackAllowed(const CandidateVersion: TAppVersion;
  CandidateIssuedAt: Int64; const CandidateChecksum, StoredState: string;
  out ErrorMessage: string; LegacyCandidateIssuedAt: Int64): Boolean;
var
  Sep1, Sep2: Integer;
  StoredVersionText, StoredTimeText, StoredChecksum: string;
  StoredVersion: TAppVersion;
  StoredIssuedAt: Int64;
begin
  Result := False;
  ErrorMessage := '';
  if StoredState = '' then
    Exit(True);
  Sep1 := Pos('|', StoredState);
  if Sep1 = 0 then
  begin
    ErrorMessage := 'Persistent update trust state is malformed; refusing update.';
    Exit;
  end;
  Sep2 := Pos('|', Copy(StoredState, Sep1 + 1, MaxInt));
  if Sep2 = 0 then
  begin
    ErrorMessage := 'Persistent update trust state is malformed; refusing update.';
    Exit;
  end;
  Inc(Sep2, Sep1);
  StoredVersionText := Copy(StoredState, 1, Sep1 - 1);
  StoredTimeText := Copy(StoredState, Sep1 + 1, Sep2 - Sep1 - 1);
  StoredChecksum := Copy(StoredState, Sep2 + 1, MaxInt);
  if StartsStr('r:', StoredTimeText) then
    Delete(StoredTimeText, 1, 2)
  else if LegacyCandidateIssuedAt >= 0 then
    CandidateIssuedAt := LegacyCandidateIssuedAt;
  if not TryStrToInt64(StoredTimeText, StoredIssuedAt) then
  begin
    ErrorMessage := 'Persistent update trust timestamp is malformed; refusing update.';
    Exit;
  end;
  if not TAppVersion.TryParse(StoredVersionText, StoredVersion) then
  begin
    ErrorMessage := 'Persistent update trust version is malformed; refusing update.';
    Exit;
  end;
  if CandidateVersion < StoredVersion then
  begin
    ErrorMessage := Format('Manifest version %s is below the previously accepted version %s.',
      [CandidateVersion.ToString, StoredVersion.ToString]);
    Exit;
  end;
  if (CandidateIssuedAt < StoredIssuedAt) or
     ((CandidateIssuedAt = StoredIssuedAt) and
      (CandidateVersion = StoredVersion) and
      not SameText(CandidateChecksum, StoredChecksum)) then
  begin
    ErrorMessage := 'Manifest timestamp or content rolls back persistent update trust state.';
    Exit;
  end;
  Result := True;
end;

{$IFDEF MSWINDOWS}
function InstallIdentityHash(const ExePath: string): string;
var
  Hash: THashSHA2;
begin
  Hash := THashSHA2.Create(SHA256);
  Hash.Update(TEncoding.UTF8.GetBytes(LowerCase(ExpandFileName(ExePath))));
  Result := BytesToHex(Hash.HashAsBytes);
end;
{$ENDIF}

function ApplyLockDirectory(const AppExe: string): string;
begin
{$IFDEF MSWINDOWS}
  Result := TPath.Combine(TPath.GetTempPath,
    'VittixAutoUpdater-Lock-' + InstallIdentityHash(AppExe));
{$ELSE}
  Result := '';
{$ENDIF}
end;

function ClearStaleApplyLock(const AppExe: string;
  MaxAgeSeconds: Integer): Boolean;
{$IFDEF MSWINDOWS}
var
  LockDir: string;
  Created: TDateTime;
  Attributes: Cardinal;
{$ENDIF}
begin
  Result := False;
{$IFDEF MSWINDOWS}
  LockDir := ApplyLockDirectory(AppExe);
  Attributes := GetFileAttributes(PChar(LockDir));
  if (Attributes = INVALID_FILE_ATTRIBUTES) or
     ((Attributes and FILE_ATTRIBUTE_DIRECTORY) = 0) then
    Exit;
  try
    Created := TDirectory.GetCreationTimeUtc(LockDir);
    if (TTimeZone.Local.ToUniversalTime(Now) - Created) * SecsPerDay <
       MaxAgeSeconds then
      Exit;
    // The lock folder is always empty, so a non-recursive removal is enough
    // and never follows a replaced link.
    Result := RemoveDirectory(PChar(LockDir));
  except
    Result := False;
  end;
{$ENDIF}
end;

function ApplyResultKeyName(const ExePath: string): string;
begin
{$IFDEF MSWINDOWS}
  Result := 'Software\VittixAutoUpdater\ApplyResult\' + InstallIdentityHash(ExePath);
{$ELSE}
  Result := '';
{$ENDIF}
end;

function ReadApplyResult(const KeyName: string; out ApplyResult: TApplyResult;
  DeleteAfterRead: Boolean; InterruptedGraceSeconds: Integer): Boolean;
{$IFDEF MSWINDOWS}
var
  Registry: TRegistry;
  Code: Integer;
  KeyInfo: TRegKeyInfo;
  CurrentTime: TFileTime;
  AgeSeconds: Int64;
{$ENDIF}
begin
  Result := False;
  ApplyResult := Default(TApplyResult);
{$IFDEF MSWINDOWS}
  if KeyName = '' then
    Exit;
  Registry := TRegistry.Create(KEY_READ);
  try
    try
      Registry.RootKey := HKEY_CURRENT_USER;
      if not Registry.OpenKeyReadOnly(KeyName) then
        Exit;
      if Registry.ValueExists('Code') and
         (Registry.GetDataType('Code') = rdInteger) then
      begin
        Code := Registry.ReadInteger('Code');
        if (Code >= Ord(Low(TApplyOutcome))) and
           (Code <= Ord(High(TApplyOutcome))) then
        begin
          ApplyResult.Outcome := TApplyOutcome(Code);
          if Registry.ValueExists('Version') then
            ApplyResult.TargetVersion := Registry.ReadString('Version');
          if Registry.ValueExists('RecoveryPath') then
            ApplyResult.RecoveryPath := Registry.ReadString('RecoveryPath');
          Result := True;
          if (ApplyResult.Outcome = aoInterrupted) and
             (InterruptedGraceSeconds > 0) then
          begin
            // An unreadable age counts as fresh: reporting later is safe.
            AgeSeconds := -1;
            if Registry.GetKeyInfo(KeyInfo) then
            begin
              GetSystemTimeAsFileTime(CurrentTime);
              AgeSeconds := (Int64(ULARGE_INTEGER(CurrentTime).QuadPart) -
                Int64(ULARGE_INTEGER(KeyInfo.FileTime).QuadPart)) div 10000000;
            end;
            if (AgeSeconds < 0) or (AgeSeconds < InterruptedGraceSeconds) then
            begin
              Registry.CloseKey;
              ApplyResult := Default(TApplyResult);
              // Leave the marker for the helper to replace.
              Exit(False);
            end;
          end;
        end;
      end;
      Registry.CloseKey;
    except
      Result := False;
    end;
  finally
    Registry.Free;
  end;
  // Remove malformed results too, so they are not reported on every start.
  if DeleteAfterRead then
    DeleteApplyResult(KeyName);
{$ENDIF}
end;

procedure DeleteApplyResult(const KeyName: string);
{$IFDEF MSWINDOWS}
var
  Registry: TRegistry;
{$ENDIF}
begin
{$IFDEF MSWINDOWS}
  if KeyName = '' then
    Exit;
  Registry := TRegistry.Create(KEY_WRITE);
  try
    try
      Registry.RootKey := HKEY_CURRENT_USER;
      if Registry.KeyExists(KeyName) then
        Registry.DeleteKey(KeyName);
    except
      // A stale result is harmless; the next helper run replaces it.
    end;
  finally
    Registry.Free;
  end;
{$ENDIF}
end;

function ApplyResultMessage(const ApplyResult: TApplyResult): string;
var
  Target: string;
begin
  if ApplyResult.TargetVersion <> '' then
    Target := ' to version ' + ApplyResult.TargetVersion
  else
    Target := '';
  case ApplyResult.Outcome of
    aoApplied:
      Result := 'Update' + Target + ' installed successfully';
    aoNotApplied:
      Result := 'Update' + Target +
        ' was not installed because the application did not close in time';
    aoRolledBack:
      Result := 'Update' + Target +
        ' failed and the previous version was restored';
    aoInterrupted:
      Result := 'Update' + Target +
        ' was interrupted before it finished, so the application may be ' +
        'partially updated. Reinstall the application if it does not work ' +
        'correctly. Backup files: ' + ApplyResult.RecoveryPath;
  else
    Result := 'Update' + Target +
      ' failed and the previous version could not be fully restored. ' +
      'Reinstall the application. Backup files: ' + ApplyResult.RecoveryPath;
  end;
end;

{$IFDEF MSWINDOWS}
function RollbackFloorMutexName(const KeyName: string): string;
var
  Hash: THashSHA2;
begin
  Hash := THashSHA2.Create(SHA256);
  Hash.Update(TEncoding.UTF8.GetBytes(LowerCase(KeyName)));
  Result := 'Local\VittixAutoUpdater-TrustState-' + BytesToHex(Hash.HashAsBytes);
end;

function PersistManifestRollbackFloorLocked(const KeyName: string;
  const Manifest: TUpdateManifest; out ErrorMessage: string): Boolean; forward;

// Serializes the read-check-write so two instances of the application cannot
// interleave and leave a lower floor than either accepted.
function PersistManifestRollbackFloor(const Manifest: TUpdateManifest;
  out ErrorMessage: string): Boolean;
var
  KeyName: string;
  Mutex: THandle;
  WaitResult: DWORD;
begin
  Result := False;
  ErrorMessage := '';
  KeyName := 'Software\VittixAutoUpdater\TrustState\' +
    InstallIdentityHash(ParamStr(0));
{$IFDEF VITTIX_TEST_REGISTRY}
  if GRollbackRegistryTestScope <> '' then
    KeyName := GRollbackRegistryTestScope;
  if GRollbackRegistryTestAccessFailure then
    KeyName := KeyName + '\' + StringOfChar('X', 1024);
{$ENDIF}
  Mutex := CreateMutex(nil, False, PChar(RollbackFloorMutexName(KeyName)));
  if Mutex = 0 then
  begin
    ErrorMessage := Format('Could not lock persistent update trust state (Windows error %d).',
      [GetLastError]);
    Exit;
  end;
  try
    WaitResult := WaitForSingleObject(Mutex, GRollbackFloorLockTimeoutMs);
    // WAIT_ABANDONED: a previous holder exited without releasing. Each
    // registry write is atomic, so the stored state is still consistent.
    if (WaitResult <> WAIT_OBJECT_0) and (WaitResult <> WAIT_ABANDONED) then
    begin
      ErrorMessage := 'Persistent update trust state is busy in another process; try again.';
      Exit;
    end;
    try
      Result := PersistManifestRollbackFloorLocked(KeyName, Manifest, ErrorMessage);
    finally
      ReleaseMutex(Mutex);
    end;
  finally
    CloseHandle(Mutex);
  end;
end;

function PersistManifestRollbackFloorLocked(const KeyName: string;
  const Manifest: TUpdateManifest; out ErrorMessage: string): Boolean;
var
  Registry: TRegistry;
  Stored, NewState: string;
  NewIssuedAt: Int64;
begin
  Result := False;
  ErrorMessage := '';
  NewIssuedAt := Round(Manifest.IssuedAt * 86400);
  Registry := TRegistry.Create(KEY_READ or KEY_WRITE);
  try
    try
      Registry.RootKey := HKEY_CURRENT_USER;
      if not Registry.OpenKey(KeyName, True) then
      begin
        ErrorMessage := 'Could not open persistent update trust state.';
        Exit;
      end;

      if Registry.ValueExists('Floor') then
      begin
        Stored := Registry.ReadString('Floor');
        if not IsManifestRollbackAllowed(Manifest.Version, NewIssuedAt,
          Manifest.Checksum, Stored, ErrorMessage,
          Trunc(Manifest.IssuedAt * 86400)) then
          Exit;
      end;

      NewState := Manifest.Version.ToString + '|r:' + IntToStr(NewIssuedAt) +
        '|' + Manifest.Checksum;
      Registry.WriteString('Floor', NewState);
      Result := True;
    except
      on E: Exception do
        ErrorMessage := 'Could not persist update trust state: ' + E.Message;
    end;
  finally
    Registry.Free;
  end;
end;
{$ENDIF}

function BatchPath(const Value: string): string;
begin
  Result := ExcludeTrailingPathDelimiter(Value);
  // ExcludeTrailingPathDelimiter('C:\') returns 'C:' rather than a root path.
  if (Length(Result) = 2) and (Result[2] = ':') then
    Result := Result + PathDelim;
  // cmd.exe expands percent signs even inside double quotes.
  Result := StringReplace(Result, '%', '%%', [rfReplaceAll]);
end;

function BuildBatchCopyCommand(const SourcePath, DestinationPath: string): string;
begin
  Result := Format('xcopy "%s\*.*" "%s" /E /Y /I',
    [BatchPath(SourcePath), BatchPath(DestinationPath)]);
end;

function BuildApplyScript(const AppExe, SourcePath, AppDir: string;
  const PayloadFiles, PreserveFiles: TArray<string>;
  WaitProcessId: Cardinal; WaitTimeoutSeconds: Integer;
  const ResultKey, TargetVersion: string): string;
var
  Lines, Backup, Install, Restore: TStringList;
  ExeName, Stage, BackupRoot, Entry, PreservedPath, Destination, Source,
    Saved, Marker, IndexText, LockDir: string;
  PreservedDestinations: TArray<string>;
  I: Integer;
  Preserve, IsExe: Boolean;

  function SameInstallPath(const Left, Right: string): Boolean;
  begin
    Result := (Length(Left) = Length(Right)) and
      (CompareStringOrdinal(PChar(Left), Length(Left), PChar(Right),
        Length(Right), 1) = CSTR_EQUAL);
  end;

  procedure CopyToDir(Commands: TStringList; const InputFile, OutputDir,
    OnFailure: string);
  begin
    Commands.Add(Format('xcopy "%s" "%s" /Y /R /H /K',
      [BatchPath(InputFile), BatchPath(OutputDir)]));
    Commands.Add('if errorlevel 1 ' + OnFailure);
  end;

  procedure EnsureDirectory(Commands: TStringList; const Path, OnFailure: string);
  begin
    Commands.Add(Format('if not exist "%0:s\" mkdir "%0:s"', [BatchPath(Path)]));
    Commands.Add(Format('if not exist "%s\" %s', [BatchPath(Path), OnFailure]));
  end;

  procedure WriteResult(const Code: string; IncludeRecoveryPath: Boolean);
  var
    Key: string;
  begin
    if ResultKey = '' then
      Exit;
    Key := 'HKCU\' + ResultKey;
    Lines.Add(Format('reg delete "%s" /f >nul 2>nul', [Key]));
    Lines.Add(Format('reg add "%s" /v Code /t REG_DWORD /d %s /f >nul 2>nul',
      [Key, Code]));
    if TargetVersion <> '' then
      Lines.Add(Format('reg add "%s" /v Version /t REG_SZ /d "%s" /f >nul 2>nul',
        [Key, TargetVersion]));
    if IncludeRecoveryPath then
      Lines.Add(Format('reg add "%s" /v RecoveryPath /t REG_SZ /d "%s" /f >nul 2>nul',
        [Key, BatchPath(Stage)]));
  end;

  procedure CleanupStage(RemoveBackup: Boolean);
  begin
    Lines.Add(Format('if exist "%0:s" del "%0:s"', [BatchPath(Stage + 'package.zip')]));
    Lines.Add(Format('rd /s /q "%s" 2>nul', [BatchPath(SourcePath)]));
    if RemoveBackup then
      Lines.Add(Format('rd /s /q "%s" 2>nul', [BatchPath(BackupRoot)]));
  end;

  procedure RequireTokenChars(const Value, Allowed, Name: string);
  var
    C: Char;
  begin
    for C in Value do
      if Pos(C, Allowed) = 0 then
        raise EArgumentException.CreateFmt('%s contains an unsupported character', [Name]);
  end;

begin
  RequireTokenChars(ResultKey,
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-\', 'ResultKey');
  if (ResultKey <> '') and ((ResultKey[1] = '\') or
     (ResultKey[Length(ResultKey)] = '\') or (Pos('\\', ResultKey) > 0)) then
    raise EArgumentException.Create('ResultKey is not a valid registry path');
  RequireTokenChars(TargetVersion, '0123456789.', 'TargetVersion');

  SetLength(PreservedDestinations, Length(PreserveFiles));
  for I := 0 to High(PreserveFiles) do
  begin
    if not IsSafeZipEntryPath(AppDir, PreserveFiles[I], PreservedDestinations[I]) then
      raise EFileSystemException.CreateFmt('Invalid PreserveFiles entry: %s',
        [PreserveFiles[I]]);
    if SameInstallPath(PreservedDestinations[I], AppExe) then
      raise EFileSystemException.Create('PreserveFiles includes the application executable');
  end;

  ExeName := ExtractFileName(AppExe);
  Stage := IncludeTrailingPathDelimiter(ExtractFileDir(
    ExcludeTrailingPathDelimiter(SourcePath)));
  BackupRoot := Stage + 'backup';
  LockDir := ApplyLockDirectory(AppExe);
  Lines := TStringList.Create;
  Backup := TStringList.Create;
  Install := TStringList.Create;
  Restore := TStringList.Create;
  try
    Lines.Add('chcp 65001 >nul');
    Lines.Add('@echo off');
    Lines.Add('setlocal DisableDelayedExpansion');
    Lines.Add('set VAU_RESTORE_FAILED=');
    Lines.Add('set VAU_LAST=-1');
    Lines.Add('set VAU_CODE=' + IntToStr(Ord(aoNotApplied)));
    Lines.Add('set RETRIES=0');
    Lines.Add('set VAU_LOCK_RETRIES=0');
    Lines.Add(Format('set VAU_LOCK_DIR=%s', [BatchPath(LockDir)]));
    // Acquire the per-installation lock to prevent concurrent applies.
    Lines.Add(':ACQUIRE_LOCK');
    Lines.Add('mkdir "%VAU_LOCK_DIR%" 2>nul');
    Lines.Add('if errorlevel 1 goto LOCK_EXISTS');
    Lines.Add('goto LOCK_ACQUIRED');
    Lines.Add(':LOCK_EXISTS');
    Lines.Add('set /a VAU_LOCK_RETRIES+=1');
    Lines.Add('if %VAU_LOCK_RETRIES% LSS 10 (timeout /t 1 /nobreak >nul & goto ACQUIRE_LOCK)');
    // Another helper owns the installation: leave its lock, result and files.
    Lines.Add('goto LOCK_BUSY');
    Lines.Add(':LOCK_ACQUIRED');
    Lines.Add('');
    if WaitProcessId <> 0 then
    begin
      if WaitTimeoutSeconds < 1 then
        raise EArgumentOutOfRangeException.Create(
          'WaitTimeoutSeconds must be positive');
      // The CSV row quotes the PID, so the match is exact and does not depend
      // on the localized "no tasks" message. A reused PID only delays the
      // update until the timeout, which leaves the installation unchanged.
      Lines.Add('set VAU_WAITED=0');
      Lines.Add(':WAITEXIT');
      Lines.Add(Format('tasklist /FI "PID eq %0:d" /NH /FO CSV 2>nul | ' +
        'find """%0:d""" >nul', [WaitProcessId]));
      Lines.Add('if errorlevel 1 goto WAITLOOP');
      Lines.Add('set /a VAU_WAITED+=1');
      Lines.Add(Format('if %%VAU_WAITED%% GEQ %d goto RENAME_FAILED',
        [WaitTimeoutSeconds]));
      Lines.Add('timeout /t 1 /nobreak >nul');
      Lines.Add('goto WAITEXIT');
    end;
    // From here on the helper may change the installation. Record that first,
    // so that if it is killed or the machine loses power, the next start
    // reports an interrupted update instead of nothing. Every exit path below
    // replaces this with the real outcome.
    WriteResult(IntToStr(Ord(aoInterrupted)), True);
    Lines.Add(':WAITLOOP');
    Lines.Add(Format('if exist "%s.old\" goto RENAME_FAILED', [BatchPath(AppExe)]));
    Lines.Add(Format('del /f /q "%s.old" 2>nul', [BatchPath(AppExe)]));
    Lines.Add(Format('ren "%s" "%s.old" 2>nul',
      [BatchPath(AppExe), BatchPath(ExeName)]));
    Lines.Add(Format('if not exist "%s" goto RENAMED', [BatchPath(AppExe)]));
    Lines.Add('set /a RETRIES+=1');
    Lines.Add('if %RETRIES% GEQ 15 goto RENAME_FAILED');
    Lines.Add('timeout /t 1 /nobreak >nul');
    Lines.Add('goto WAITLOOP');
    Lines.Add(':RENAMED');
    Lines.Add(Format('if not exist "%s.old" goto RENAME_FAILED', [BatchPath(AppExe)]));
    Lines.Add(Format('mkdir "%s" || goto RESTORE_EXE', [BatchPath(BackupRoot)]));

    for I := 0 to High(PayloadFiles) do
    begin
      Entry := PayloadFiles[I];
      if not IsSafeZipEntryPath(AppDir, Entry, Destination) or
         not IsSafeZipEntryPath(SourcePath, Entry, Source) or
         not IsSafeZipEntryPath(BackupRoot + '\files', Entry, Saved) then
        raise EFileSystemException.CreateFmt('Invalid install file: %s', [Entry]);
      if SameInstallPath(Destination, AppExe + '.old') then
        raise EFileSystemException.Create('Payload may not replace the executable backup');

      IndexText := IntToStr(I);
      IsExe := SameInstallPath(Destination, AppExe);
      Preserve := False;
      for PreservedPath in PreservedDestinations do
        if SameInstallPath(PreservedPath, Destination) then
        begin
          Preserve := True;
          Break;
        end;
      Marker := BatchPath(BackupRoot + '\preserve-' + IndexText);

      if not IsExe then
      begin
        Backup.Add(Format('if exist "%s\" goto RESTORE_EXE', [BatchPath(Destination)]));
        Backup.Add(Format('if not exist "%s" goto BACKED_UP_%s',
          [BatchPath(Destination), IndexText]));
        if Preserve then
          Backup.Add(Format('mkdir "%s" || goto RESTORE_EXE', [Marker]))
        else
        begin
          EnsureDirectory(Backup, ExtractFileDir(Saved), 'goto RESTORE_EXE');
          CopyToDir(Backup, Destination, ExtractFileDir(Saved), 'goto RESTORE_EXE');
        end;
        Backup.Add(':BACKED_UP_' + IndexText);
      end;

      if Preserve then
        Install.Add(Format('if exist "%s\" goto COPIED_%s', [Marker, IndexText]));
      EnsureDirectory(Install, ExtractFileDir(Destination), 'goto COPY_FAILED');
      Install.Add('set VAU_LAST=' + IndexText);
      CopyToDir(Install, Source, ExtractFileDir(Destination), 'goto COPY_FAILED');
      if Preserve then
        Install.Add(':COPIED_' + IndexText);

      if IsExe then
        Continue;
      Restore.Add('if %VAU_LAST% LSS ' + IndexText + ' goto RESTORED_' + IndexText);
      if Preserve then
        Restore.Add(Format('if exist "%s\" goto RESTORED_%s', [Marker, IndexText]));
      Restore.Add(Format('if not exist "%s" goto REMOVE_NEW_%s', [BatchPath(Saved), IndexText]));
      Restore.Add('if not %VAU_LAST% == ' + IndexText + ' goto RESTORE_FILE_' + IndexText);
      // A sharing violation can leave the installed file unchanged.
      Restore.Add(Format('fc /b "%s" "%s" >nul 2>nul',
        [BatchPath(Saved), BatchPath(Destination)]));
      Restore.Add('if not errorlevel 1 goto RESTORED_' + IndexText);
      Restore.Add(':RESTORE_FILE_' + IndexText);
      CopyToDir(Restore, Saved, ExtractFileDir(Destination), 'set VAU_RESTORE_FAILED=1');
      Restore.Add('goto RESTORED_' + IndexText);
      Restore.Add(':REMOVE_NEW_' + IndexText);
      Restore.Add(Format('if exist "%0:s" del /f /q "%0:s" 2>nul', [BatchPath(Destination)]));
      Restore.Add(Format('if exist "%s" set VAU_RESTORE_FAILED=1', [BatchPath(Destination)]));
      Restore.Add(':RESTORED_' + IndexText);
    end;

    Lines.AddStrings(Backup);
    Lines.AddStrings(Install);
    Lines.Add(Format('if not exist "%s" goto COPY_FAILED', [BatchPath(AppExe)]));
    // Record the outcome before the restarted application can look for it.
    WriteResult(IntToStr(Ord(aoApplied)), False);
    Lines.Add(Format('start "" "%s"', [BatchPath(AppExe)]));
    CleanupStage(True);
    Lines.Add('rd /s /q "%VAU_LOCK_DIR%" 2>nul');
    // Leave the batch context before removing its source file and the then
    // empty staging directory.
    Lines.Add(Format('(goto) 2>nul & del "%%~f0" & rd "%s" 2>nul & exit /b 0',
      [BatchPath(Stage)]));

    Lines.Add(':COPY_FAILED');
    Lines.Add('set VAU_CODE=' + IntToStr(Ord(aoRolledBack)));
    Lines.Add(Format('if exist "%0:s" del /f /q "%0:s" 2>nul', [BatchPath(AppExe)]));
    Lines.AddStrings(Restore);
    Lines.Add(':RESTORE_EXE');
    Lines.Add(Format('ren "%s.old" "%s" || goto RESTORE_FAILED',
      [BatchPath(AppExe), BatchPath(ExeName)]));
    Lines.Add('if defined VAU_RESTORE_FAILED goto RESTORE_FAILED');
    WriteResult('%VAU_CODE%', False);
    Lines.Add(Format('start "" "%s"', [BatchPath(AppExe)]));
    Lines.Add('goto CLEANUP_FAILED');

    Lines.Add(':RENAME_FAILED');
    // Nothing in the installation was changed.
    WriteResult(IntToStr(Ord(aoNotApplied)), False);
    Lines.Add(':CLEANUP_FAILED');
    CleanupStage(True);
    Lines.Add('rd /s /q "%VAU_LOCK_DIR%" 2>nul');
    Lines.Add(Format('(goto) 2>nul & del "%%~f0" & rd "%s" 2>nul & exit /b 1',
      [BatchPath(Stage)]));

    Lines.Add(':LOCK_BUSY');
    // This helper changed nothing and does not own the lock or the result key,
    // so it removes only its own staging directory.
    CleanupStage(True);
    Lines.Add(Format('(goto) 2>nul & del "%%~f0" & rd "%s" 2>nul & exit /b 1',
      [BatchPath(Stage)]));

    Lines.Add(':RESTORE_FAILED');
    // Keep the backup and this staging directory for manual recovery.
    WriteResult(IntToStr(Ord(aoRestoreFailed)), True);
    CleanupStage(False);
    Lines.Add('rd /s /q "%VAU_LOCK_DIR%" 2>nul');
    Lines.Add('exit /b 2');
    Result := Lines.Text;
  finally
    Restore.Free;
    Install.Free;
    Backup.Free;
    Lines.Free;
  end;
end;

function IsSafeZipEntryPath(const DestinationPath, EntryName: string;
  out FullPath: string): Boolean;
var
  RootPath, Normalized, Component, BaseName: string;
  I, StartAt, PartCount, DotAt: Integer;
  C: Char;
begin
  Result := False;
  FullPath := '';
  if (EntryName = '') or (EntryName[1] in ['/', '\']) or
     (Pos(':', EntryName) > 0) or
     (Pos(#0, EntryName) > 0) then
    Exit;

  try
    if TPath.IsPathRooted(EntryName) then
      Exit;
    Normalized := StringReplace(EntryName, '/', '\', [rfReplaceAll]);
    if (Normalized <> '') and (Normalized[Length(Normalized)] = '\') then
      Delete(Normalized, Length(Normalized), 1);
    if Normalized = '' then
      Exit;
    if (Copy(Normalized, 1, 2) = '\\') or
       (Copy(Normalized, 1, 4) = '\\?\') or
       (Copy(Normalized, 1, 4) = '\\.\') then
      Exit;
    PartCount := 0;
    StartAt := 1;
    for I := 1 to Length(Normalized) + 1 do
      if (I > Length(Normalized)) or (Normalized[I] = '\') then
      begin
        Component := Copy(Normalized, StartAt, I - StartAt);
        if (Component = '') or (Component = '.') or (Component = '..') or
           (Component[Length(Component)] = '.') or
           (Component[Length(Component)] = ' ') then
          Exit;
        Inc(PartCount);
        if PartCount > 32 then
          Exit;
        for C in Component do
          if (Ord(C) < 32) or (C in ['<', '>', '"', '|', '?', '*']) then
            Exit;
        DotAt := Pos('.', Component);
        if DotAt > 0 then
          BaseName := Copy(Component, 1, DotAt - 1)
        else
          BaseName := Component;
        if Pos('|' + UpperCase(BaseName) + '|',
          '|CON|PRN|AUX|NUL|COM1|COM2|COM3|COM4|COM5|COM6|COM7|COM8|COM9|' +
          'LPT1|LPT2|LPT3|LPT4|LPT5|LPT6|LPT7|LPT8|LPT9|') > 0 then
          Exit;
        StartAt := I + 1;
      end;
    RootPath := IncludeTrailingPathDelimiter(TPath.GetFullPath(DestinationPath));
    FullPath := TPath.GetFullPath(TPath.Combine(DestinationPath, Normalized));
    Result := (Length(Normalized) <= 240) and (Length(FullPath) < 260) and
      SameText(Copy(FullPath, 1, Length(RootPath)), RootPath);
  except
    FullPath := '';
    Result := False;
  end;
end;

function RequiresAuthenticodeVerification(const FileName: string): Boolean;
const
  SignedExtensions: array[0..9] of string = ('.exe', '.dll', '.bpl', '.ocx',
    '.cpl', '.sys', '.drv', '.scr', '.com', '.msi');
var
  Extension, Candidate: string;
begin
  Result := False;
  Extension := ExtractFileExt(FileName);
  for Candidate in SignedExtensions do
    if SameText(Extension, Candidate) then
      Exit(True);
end;

function UsesShortNameAlias(const RootDir, Path: string): Boolean;
{$IFDEF MSWINDOWS}
  function LongForm(const Value: string; out LongValue: string): Boolean;
  var
    Needed, Written: DWORD;
  begin
    Needed := GetLongPathName(PChar(Value), nil, 0);
    Result := Needed > 0;
    if not Result then
      Exit;
    SetLength(LongValue, Needed);
    Written := GetLongPathName(PChar(Value), PChar(LongValue), Needed);
    Result := (Written > 0) and (Written < Needed);
    if Result then
      SetLength(LongValue, Written);
  end;

var
  Root, Target, LongRoot, LongTarget, Relative, LongRelative: string;
{$ENDIF}
begin
{$IFDEF MSWINDOWS}
  Result := True;
  Root := IncludeTrailingPathDelimiter(RootDir);
  Target := ExcludeTrailingPathDelimiter(Path);
  if SameText(Target, ExcludeTrailingPathDelimiter(RootDir)) then
    Exit(False);
  if not StartsText(Root, Target) then
    Exit;
  if not LongForm(ExcludeTrailingPathDelimiter(RootDir), LongRoot) or
     not LongForm(Target, LongTarget) then
    Exit;
  LongRoot := IncludeTrailingPathDelimiter(LongRoot);
  if not StartsText(LongRoot, LongTarget) then
    Exit;
  Relative := Copy(Target, Length(Root) + 1, MaxInt);
  LongRelative := Copy(LongTarget, Length(LongRoot) + 1, MaxInt);
  Result := not SameText(Relative, LongRelative);
{$ELSE}
  Result := False;
{$ENDIF}
end;

function VerifyAuthenticodeFile(const FileName: string): Boolean;
begin
  Result := VerifyAuthenticodeFilePinned(FileName, nil);
end;

procedure GetAuthenticodeRevocationFlags(CheckRevocation: Boolean;
  out RevocationChecks, ProviderFlags: Cardinal);
begin
{$IFDEF MSWINDOWS}
  if CheckRevocation then
  begin
    // Check every certificate except the trusted root, which is not
    // revocable through CRLs or OCSP. An unreachable revocation server makes
    // WinVerifyTrust fail, so verification fails closed.
    RevocationChecks := WTD_REVOKE_WHOLECHAIN;
    ProviderFlags := WTD_REVOCATION_CHECK_CHAIN_EXCLUDE_ROOT;
  end
  else
  begin
    RevocationChecks := WTD_REVOKE_NONE;
    ProviderFlags := 0;
  end;
{$ELSE}
  RevocationChecks := 0;
  ProviderFlags := 0;
{$ENDIF}
end;

function VerifyAuthenticodeFilePinned(const FileName: string;
  const PinnedThumbprints: TArray<string>; CheckRevocation: Boolean): Boolean;
{$IFDEF MSWINDOWS}
var
  FileInfo: WINTRUST_FILE_INFO;
  TrustData: WINTRUST_DATA;
  ActionId: TGUID;
  Status: LongInt;
  Thumbprint: string;
  RevocationChecks, ProviderFlags: Cardinal;
{$ENDIF}
begin
{$IFDEF MSWINDOWS}
  FillChar(FileInfo, SizeOf(FileInfo), 0);
  FileInfo.cbStruct := SizeOf(FileInfo);
  FileInfo.pcwszFilePath := PWideChar(FileName);

  GetAuthenticodeRevocationFlags(CheckRevocation, RevocationChecks, ProviderFlags);
  FillChar(TrustData, SizeOf(TrustData), 0);
  TrustData.cbStruct := SizeOf(TrustData);
  TrustData.dwUIChoice := WTD_UI_NONE;
  TrustData.fdwRevocationChecks := RevocationChecks;
  TrustData.dwProvFlags := ProviderFlags;
  TrustData.dwUnionChoice := WTD_CHOICE_FILE;
  TrustData.pFile := @FileInfo;
  TrustData.dwStateAction := WTD_STATEACTION_VERIFY;
  ActionId := WINTRUST_ACTION_GENERIC_VERIFY_V2;
  Status := WinVerifyTrust(INVALID_HANDLE_VALUE, ActionId, @TrustData);

  TrustData.dwStateAction := WTD_STATEACTION_CLOSE;
  WinVerifyTrust(INVALID_HANDLE_VALUE, ActionId, @TrustData);
  Result := Status = 0;
  if Result and (Length(PinnedThumbprints) > 0) then
  begin
    Result := TryGetAuthenticodeThumbprint(FileName, Thumbprint) and
      IsThumbprintPinned(Thumbprint, PinnedThumbprints);
  end;
{$ELSE}
  Result := False;
{$ENDIF}
end;

function IsThumbprintPinned(const Thumbprint: string;
  const PinnedThumbprints: TArray<string>): Boolean;
var
  I: Integer;
  NormalizedThumbprint, Pin: string;
begin
  Result := False;
  NormalizedThumbprint := UpperCase(StringReplace(
    StringReplace(Trim(Thumbprint), ' ', '', [rfReplaceAll]),
    ':', '', [rfReplaceAll]));
  for I := 0 to High(PinnedThumbprints) do
  begin
    Pin := UpperCase(StringReplace(
      StringReplace(Trim(PinnedThumbprints[I]), ' ', '', [rfReplaceAll]),
      ':', '', [rfReplaceAll]));
    if ConstantTimeEquals(NormalizedThumbprint, Pin) then
      Exit(True);
  end;
end;

{$IFDEF MSWINDOWS}
function CreatePrivateUpdateDirectory(const Directory: string): Boolean;
var
  SecurityDescriptor: Pointer;
  SecurityAttributes: SECURITY_ATTRIBUTES;
begin
  Result := False;
  SecurityDescriptor := nil;
  if not ConvertStringSecurityDescriptorToSecurityDescriptorW(
    'D:P(A;OICI;FA;;;OW)(A;OICI;FA;;;SY)', 1,
    SecurityDescriptor, nil) then
    Exit;
  try
    SecurityAttributes.nLength := SizeOf(SecurityAttributes);
    SecurityAttributes.lpSecurityDescriptor := SecurityDescriptor;
    SecurityAttributes.bInheritHandle := False;
    Result := CreateDirectory(PChar(Directory), @SecurityAttributes);
  finally
    LocalFree(HLOCAL(SecurityDescriptor));
  end;
end;
{$ENDIF}

{ TUpdateEngine }

constructor TUpdateEngine.Create(const Config: TUpdaterConfig);
begin
  inherited Create;
{$IFNDEF MSWINDOWS}
  raise EUpdaterException.Create(
    'VittixAutoUpdater is not supported on this platform (Windows only)');
{$ENDIF}
  FConfig := Config;
  FStateLock := TCriticalSection.Create;
  FQueuedEvents := TQueue<TThreadProcedure>.Create;
  FRestartAfterInstall := True;
  FNetwork := TUpdateNetworkManager.Create;
  SetConfig(Config);

  ReportSecurityWarnings;

  FState := usIdle;
  FDownloadedFile := '';
  FExtractPath := '';
  PrepareCancellation;

  ReadCurrentVersion(ParamStr(0));
  CleanupStaleStaging;
end;

function TUpdateEngine.TakePreviousApplyResult(
  out ApplyResult: TApplyResult): Boolean;
begin
  Result := ReadApplyResult(ApplyResultKeyName(ParamStr(0)), ApplyResult, True);
end;

function TUpdateEngine.CleanupStaleStaging: Integer;
begin
  Result := 0;
{$IFDEF MSWINDOWS}
  try
    Result := SweepStaleStagingDirectories(
      GetPrivateStagingBase(FConfig.TempFolder), StaleStagingAgeSeconds);
  except
    // Cleanup is best effort; an invalid staging root is reported when an
    // update actually needs it.
  end;
{$ENDIF}
end;

procedure TUpdateEngine.ReadCurrentVersion(const FileName: string);
begin
{$IFDEF MSWINDOWS}
  FHasCurrentVersion := GetFileVersion(FileName, FCurrentVersion);
{$ENDIF}
end;

procedure TUpdateEngine.SetCurrentVersion(const Value: TAppVersion);
begin
  FCurrentVersion := Value;
  FHasCurrentVersion := True;
end;

{$IFDEF VITTIX_TEST_LOOPBACK}
procedure TUpdateEngine.SetCurrentVersionFromFileForTests(const FileName: string);
begin
  ReadCurrentVersion(FileName);
end;

procedure TUpdateEngine.EnableLoopbackHttpForTests;
begin
  FNetwork.AllowLoopbackHttpForTests := True;
end;

function TUpdateEngine.WaitForCheckWorkerForTests(Timeout: Cardinal): Boolean;
begin
  if not Assigned(FCheckThread) then
    Exit(True);
  Result := WaitForSingleObject(FCheckThread.Handle, Timeout) = WAIT_OBJECT_0;
end;

function TUpdateEngine.ExtractArchiveForTests(const ZipFile, DestPath: string): Boolean;
var
  ErrorMessage: string;
begin
  FStateLock.Acquire;
  try
    PrepareCancellation;
  finally
    FStateLock.Release;
  end;
  SetState(usExtracting, 'Extracting update');
  Result := ExtractUpdate(ZipFile, DestPath, ErrorMessage);
  if Result then
    SetState(usReady, 'Update extracted');
end;

function TUpdateEngine.ExtractDownloadedPackageForTests(
  out ExtractedPath: string): Boolean;
var
  ErrorMessage: string;
begin
  ExtractedPath := '';
  Result := False;
  if FDownloadedFile = '' then
    Exit;
  FExtractPath := GetTempExtractPath;
  ExtractedPath := FExtractPath;
  Result := ExtractUpdate(FDownloadedFile, FExtractPath, ErrorMessage);
  if not Result then
    CleanupTempFiles;
end;

function TUpdateEngine.ApplyArchiveForTests(const ZipFile: string;
  out OperationStagingPath: string): Boolean;
begin
  OperationStagingPath := '';
  Result := False;
  FDownloadedFile := GetTempZipFile;
  TFile.Copy(ZipFile, FDownloadedFile);
  OperationStagingPath := FStagingPath;
  SetState(usReady, 'Test package ready');
  Result := ApplyUpdate;
end;
{$ENDIF}

destructor TUpdateEngine.Destroy;
begin
  Cancel;
  if Assigned(FCheckThread) then
  begin
    FCheckThread.WaitFor;
    TThread.RemoveQueuedEvents(FCheckThread);
    FreeAndNil(FCheckThread);
  end;
  CleanupTempFiles;
  TThread.RemoveQueuedEvents(DispatchQueuedEvent);
  FQueuedEvents.Free;
  FNetwork.Free;
  FStateLock.Free;
  inherited;
end;

function TUpdateEngine.CancelRequested: Boolean;
begin
  Result := TInterlocked.CompareExchange(FCancelRequested, 0, 0) <> 0;
end;

procedure TUpdateEngine.PrepareCancellation;
begin
  TInterlocked.Exchange(FCancelRequested, 0);
  FNetwork.ClearCancellation;
end;

procedure TUpdateEngine.QueueEvent(const Action: TThreadProcedure);
begin
  FStateLock.Acquire;
  try
    FQueuedEvents.Enqueue(Action);
    TThread.Queue(nil, DispatchQueuedEvent);
  finally
    FStateLock.Release;
  end;
end;

procedure TUpdateEngine.DispatchQueuedEvent;
var
  Action: TThreadProcedure;
begin
  FStateLock.Acquire;
  try
    if FQueuedEvents.Count = 0 then
      Exit;
    Action := FQueuedEvents.Dequeue();
  finally
    FStateLock.Release;
  end;
  Action();
end;

procedure TUpdateEngine.NotifyState(NewState: TUpdateState; const StatusMsg: string);
var
  QueuedMessage: string;
begin
  // Recorded even without a handler, so callers can poll StatusMessage.
  FStateLock.Acquire;
  try
    FStatusMessage := StatusMsg;
  finally
    FStateLock.Release;
  end;
  if not Assigned(FOnStateChange) then
    Exit;
  if FSynchronizeEvents and (GetCurrentThreadId <> MainThreadID) then
  begin
    QueuedMessage := StatusMsg;
    QueueEvent(
      procedure
      begin
        if Assigned(FOnStateChange) then
          FOnStateChange(Self, NewState, QueuedMessage);
      end);
  end
  else
    FOnStateChange(Self, NewState, StatusMsg);
end;

procedure TUpdateEngine.NotifyProgress(Sender: TObject; BytesRead, TotalBytes: Int64;
  var Abort: Boolean);
begin
  if not Assigned(FOnDownloadProgress) then
    Exit;
  if FSynchronizeEvents and (GetCurrentThreadId <> MainThreadID) then
    QueueEvent(
      procedure
      var
        CancelDownload: Boolean;
      begin
        CancelDownload := False;
        if Assigned(FOnDownloadProgress) then
          FOnDownloadProgress(Self, BytesRead, TotalBytes, CancelDownload);
        if CancelDownload then
          Cancel;
      end)
  else
    FOnDownloadProgress(Sender, BytesRead, TotalBytes, Abort);
end;

procedure TUpdateEngine.SetState(NewState: TUpdateState; const StatusMsg: string);
begin
  FStateLock.Acquire;
  try
    if CancelRequested and (NewState <> usCancelled) then
      Exit;
    FState := NewState;
  finally
    FStateLock.Release;
  end;
  NotifyState(NewState, StatusMsg);
end;

function TUpdateEngine.GetStatusMessage: string;
begin
  FStateLock.Acquire;
  try
    Result := FStatusMessage;
  finally
    FStateLock.Release;
  end;
end;

procedure TUpdateEngine.SetConfig(const Value: TUpdaterConfig);
begin
  FConfig := Value;
  if not Assigned(FNetwork) then
    Exit;
  FNetwork.ConnectionTimeout := Value.ConnectionTimeout * 1000;
  FNetwork.MaxRetries := Value.MaxRetries;
  FNetwork.MaxManifestAgeDays := Value.MaxManifestAgeDays;
  if Trim(Value.UserAgent) <> '' then
    FNetwork.UserAgent := Value.UserAgent
  else
    FNetwork.UserAgent := DefaultUserAgent;
  FNetwork.RequireHttps := Value.RequireHttps;
  FNetwork.VerifyManifestSignatures := Value.VerifyManifestSignature;
  FNetwork.ManifestPublicKey := Value.ManifestPublicKey;
  FNetwork.ManifestTrustedPublicKeys := Value.ManifestTrustedPublicKeys;
  FNetwork.AllowInsecureUnsignedManifests :=
    Value.AllowInsecureUnsignedManifests;
end;

procedure TUpdateEngine.QueueCheckCompletion(OperationGeneration: Int64;
  const Action: TThreadProcedure);
var
  QueuedAction, Completion: TThreadProcedure;
begin
  // Completion must not block the worker on a main-thread Synchronize call.
  // A consumer may immediately start the next check from the terminal
  // callback; it can safely wait for this worker because it no longer needs
  // the main thread to return.
  QueuedAction := Action;
  Completion := procedure
    begin
      if OperationGeneration <> TInterlocked.Read(FCheckOperationGeneration) then
        Exit;
      QueuedAction();
    end;
  TThread.Queue(FCheckThread, Completion);
end;

function TUpdateEngine.GetTempZipFile: string;
begin
  if FStagingPath = '' then
  begin
    FStagingBase := GetPrivateStagingBase(FConfig.TempFolder);
    FStagingPath := AllocatePrivateStagingDirectory(FStagingBase);
  end;
  Result := IncludeTrailingPathDelimiter(FStagingPath) + 'package.zip';
end;

function TUpdateEngine.GetTempExtractPath: string;
begin
  if FStagingPath = '' then
    raise EFileSystemException.Create('Private staging context is not allocated');
  Result := IncludeTrailingPathDelimiter(FStagingPath) + 'payload';
end;

procedure TUpdateEngine.CleanupTempFiles;
begin
  if (FStagingPath <> '') and
     not SafeDeletePrivateStagingDirectory(FStagingPath, FStagingBase) then
  begin
    OutputDebugString(PChar('VittixAutoUpdater: safe staging cleanup failed: ' +
      FStagingPath));
    Exit;
  end;
  FDownloadedFile := '';
  FExtractPath := '';
  FStagingPath := '';
  FStagingBase := '';
end;

function WindowsInstallDriveType(const RootPath: string): Cardinal;
begin
  Result := GetDriveType(PChar(RootPath));
end;

function CheckInstallLocation(const ExePath: string; out ErrorMessage: string;
  DriveTypeLookup: TInstallDriveTypeLookup): Boolean; overload;
begin
  ErrorMessage := '';
  if Copy(ExePath, 1, 2) = '\\' then
    ErrorMessage := UnsupportedUncInstall
  else if (Length(ExePath) >= 3) and (ExePath[2] = ':') and
    (DriveTypeLookup(Copy(ExePath, 1, 2) + '\') = DRIVE_REMOTE) then
    ErrorMessage := UnsupportedNetworkInstall;
  Result := ErrorMessage = '';
end;

function CheckInstallLocation(const ExePath: string; out ErrorMessage: string): Boolean;
begin
  Result := CheckInstallLocation(ExePath, ErrorMessage, WindowsInstallDriveType);
end;

function TUpdateEngine.CheckRunningInstallLocation(out ErrorMessage: string): Boolean;
begin
{$IFDEF VITTIX_TEST_LOOPBACK}
  if Assigned(FInstallDriveTypeForTests) then
    Exit(CheckInstallLocation(ParamStr(0), ErrorMessage, FInstallDriveTypeForTests));
{$ENDIF}
  Result := CheckInstallLocation(ParamStr(0), ErrorMessage);
end;

procedure TUpdateEngine.CheckForUpdate(Callback: TUpdateCheckCallback);
var
  ErrorMsg, TrustedKey: string;
  OperationGeneration: Int64;
begin
  if FWorkerActive or not (FState in [usIdle, usAvailable, usFailed, usCancelled]) then
    Exit;

  if Assigned(FCheckThread) then
  begin
    // Queued completion does not wait for the UI thread. Waiting here is
    // therefore safe even when this call is made from the completion callback.
    FCheckThread.WaitFor;
    FreeAndNil(FCheckThread);
  end;

  if not CheckRunningInstallLocation(ErrorMsg) then
  begin
    PrepareCancellation;
    SetState(usFailed, ErrorMsg);
    if Assigned(Callback) then
      Callback(ucrError, TUpdateManifest.Empty, ErrorMsg);
    Exit;
  end;

  if (not FConfig.VerifyManifestSignature) and
     (not FConfig.AllowInsecureUnsignedManifests) then
  begin
    ErrorMsg :=
      'Manifest signature verification is mandatory. Set '
      + 'AllowInsecureUnsignedManifests=True only for an explicit insecure migration.';
    SetState(usFailed, ErrorMsg);
    if Assigned(Callback) then
      Callback(ucrError, TUpdateManifest.Empty, ErrorMsg);
    Exit;
  end;

  if FConfig.VerifyManifestSignature then
  begin
    if (Trim(FConfig.ManifestPublicKey) = '') and
       (Length(FConfig.ManifestTrustedPublicKeys) = 0) then
    begin
      ErrorMsg := 'A trusted manifest signing public key is required.';
      SetState(usFailed, ErrorMsg);
      if Assigned(Callback) then
        Callback(ucrError, TUpdateManifest.Empty, ErrorMsg);
      Exit;
    end;
    if (Trim(FConfig.ManifestPublicKey) <> '') and
       (ManifestSigningKeyId(FConfig.ManifestPublicKey) = '') then
    begin
      ErrorMsg := 'ManifestPublicKey is not a valid ECDSA P-256 X||Y key.';
      SetState(usFailed, ErrorMsg);
      if Assigned(Callback) then
        Callback(ucrError, TUpdateManifest.Empty, ErrorMsg);
      Exit;
    end;
    for TrustedKey in FConfig.ManifestTrustedPublicKeys do
      if ManifestSigningKeyId(TrustedKey) = '' then
      begin
        ErrorMsg := 'ManifestTrustedPublicKeys contains an invalid ECDSA P-256 key.';
        SetState(usFailed, ErrorMsg);
        if Assigned(Callback) then
          Callback(ucrError, TUpdateManifest.Empty, ErrorMsg);
        Exit;
      end;
  end;

  if not FHasCurrentVersion then
  begin
    ErrorMsg := 'Cannot read the installed executable version resource. Set CurrentVersion explicitly.';
    SetState(usFailed, ErrorMsg);
    if Assigned(Callback) then
      Callback(ucrError, TUpdateManifest.Empty, ErrorMsg);
    Exit;
  end;

  FStateLock.Acquire;
  try
    if FWorkerActive or not (FState in [usIdle, usAvailable, usFailed, usCancelled]) then
      Exit;
    PrepareCancellation;
    OperationGeneration := TInterlocked.Increment(FCheckOperationGeneration);
    FState := usChecking;
  finally
    FStateLock.Release;
  end;
  NotifyState(usChecking, 'Checking for updates...');
  if OperationGeneration <> TInterlocked.Read(FCheckOperationGeneration) then
    Exit;

  FCheckThread := TThread.CreateAnonymousThread(
    procedure
    var
      Manifest: TUpdateManifest;
      Success: Boolean;
      ErrorMsg: string;
      TrustStateSaved: Boolean;
    begin
      try
{$IFDEF VITTIX_TEST_LOOPBACK}
        if Assigned(FBeforeManifestFetchForTests) then
          FBeforeManifestFetchForTests(Self);
{$ENDIF}
        Success :=
          FNetwork.FetchManifest(
            FConfig.ManifestUrls,
            FConfig.AppName,
            Manifest, False);

        if CancelRequested then
          Exit;

        if not Success then
        begin
          ErrorMsg := FNetwork.LastError;
          QueueCheckCompletion(OperationGeneration,
            procedure
            begin
              SetState(usFailed, ErrorMsg);
              if OperationGeneration <> TInterlocked.Read(FCheckOperationGeneration) then
                Exit;
              if Assigned(Callback) then
                Callback(ucrError, TUpdateManifest.Empty, ErrorMsg);
            end);
          Exit;
        end;

{$IFDEF MSWINDOWS}
        if FConfig.VerifyManifestSignature then
        begin
          FStateLock.Acquire;
          try
            if CancelRequested then
              Exit;
            TrustStateSaved := PersistManifestRollbackFloor(Manifest, ErrorMsg);
          finally
            FStateLock.Release;
          end;
          if not TrustStateSaved then
          begin
            QueueCheckCompletion(OperationGeneration,
              procedure
              begin
                SetState(usFailed, ErrorMsg);
                if OperationGeneration <> TInterlocked.Read(FCheckOperationGeneration) then
                  Exit;
                if Assigned(Callback) then
                  Callback(ucrError, TUpdateManifest.Empty, ErrorMsg);
              end);
            Exit;
          end;
        end;
{$ENDIF}

        if IsVersionAllowed(FCurrentVersion, Manifest.Version,
          not FConfig.VerifyManifestSignature and FConfig.AllowDowngrade and
          FConfig.AllowInsecureUnsignedManifests) and
          (Manifest.Version <> FCurrentVersion) then
        begin
          if Manifest.MinVersion.IsValid and
             (FCurrentVersion < Manifest.MinVersion) then
          begin
            ErrorMsg :=
              Format(
                'Cannot update from %s. Minimum required: %s',
                [FCurrentVersion.ToString,
                 Manifest.MinVersion.ToString]);

            QueueCheckCompletion(OperationGeneration,
              procedure
              begin
                SetState(usFailed, ErrorMsg);
                if OperationGeneration <> TInterlocked.Read(FCheckOperationGeneration) then
                  Exit;
                if Assigned(Callback) then
                  Callback(ucrError, Manifest, ErrorMsg);
              end);
            Exit;
          end;

          QueueCheckCompletion(OperationGeneration,
            procedure
            begin
              FLastManifest := Manifest;
              SetState(usAvailable, 'Update available');
              if OperationGeneration <> TInterlocked.Read(FCheckOperationGeneration) then
                Exit;
              if Assigned(Callback) then
                Callback(ucrUpdateAvailable, Manifest, '');
            end);
        end
        else
        begin
          QueueCheckCompletion(OperationGeneration,
            procedure
            begin
              SetState(usIdle, 'No updates');
              if OperationGeneration <> TInterlocked.Read(FCheckOperationGeneration) then
                Exit;
              if Assigned(Callback) then
                Callback(ucrNoUpdateAvailable, Manifest, '');
            end);
        end;

      except
        on E: Exception do
        begin
          ErrorMsg := E.Message;
          QueueCheckCompletion(OperationGeneration,
            procedure
            begin
              SetState(usFailed, ErrorMsg);
              if OperationGeneration <> TInterlocked.Read(FCheckOperationGeneration) then
                Exit;
              if Assigned(Callback) then
                Callback(ucrError, TUpdateManifest.Empty, ErrorMsg);
            end);
        end;
      end;
    end
  );
  FCheckThread.FreeOnTerminate := False;
  FCheckThread.Start;
end;

function TUpdateEngine.GetOnLog: TNetworkLogEvent;
begin
  Result := FNetwork.OnLog;
end;

procedure TUpdateEngine.SetOnLog(const Value: TNetworkLogEvent);
begin
  FNetwork.OnLog := Value;
end;

procedure TUpdateEngine.SetOnSecurityWarning(const Value: TSecurityWarningEvent);
begin
  FOnSecurityWarning := Value;
  ReportSecurityWarnings;
end;

procedure TUpdateEngine.ReportSecurityWarnings;
begin
  if not FConfig.VerifyManifestSignature then
  begin
    OutputDebugString(
      'VittixAutoUpdater: INSECURE unsigned manifest mode is enabled.');
    if Assigned(FOnSecurityWarning) then
      FOnSecurityWarning(Self,
        'INSECURE unsigned manifest mode is enabled.');
  end;
  if (Trim(FConfig.ManifestPublicKey) = '') and
     (Length(FConfig.ManifestTrustedPublicKeys) = 0) then
  begin
    OutputDebugString(
      'VittixAutoUpdater: ManifestPublicKey is not configured.');
    if Assigned(FOnSecurityWarning) then
      FOnSecurityWarning(Self, 'ManifestPublicKey is not configured.');
  end;
end;

function TUpdateEngine.DownloadUpdate(const Manifest: TUpdateManifest): Boolean;
var
  ErrorMessage: string;
begin
  Result := DownloadUpdate(Manifest, ErrorMessage);
end;

function TUpdateEngine.DownloadUpdate(const Manifest: TUpdateManifest;
  out ErrorMessage: string): Boolean;
begin
  Result := False;
  ErrorMessage := '';

  FStateLock.Acquire;
  try
    if FWorkerActive or (FState <> usAvailable) then
      Exit;
    PrepareCancellation;
    FWorkerActive := True;
    FState := usDownloading;
  finally
    FStateLock.Release;
  end;

  try
    if not CheckRunningInstallLocation(ErrorMessage) then
    begin
      SetState(usFailed, ErrorMessage);
      Exit;
    end;
    if FConfig.RequireChecksum and (Trim(Manifest.Checksum) = '') then
    begin
      ErrorMessage := 'Manifest has no checksum - refusing to download unverifiable update';
      SetState(usFailed, ErrorMessage);
      Exit;
    end;

    NotifyState(usDownloading, 'Downloading update...');
    if CancelRequested then
      Exit;

    try
      FDownloadedFile := GetTempZipFile;
      FDownloadedVersion := Manifest.Version;

      Result :=
        FNetwork.DownloadFile(
          Manifest.DownloadUrl,
          FDownloadedFile,
          NotifyProgress,
          Manifest.Checksum,
          Manifest.FileSize, False);
      FStateLock.Acquire;
      try
        Result := Result and not CancelRequested;
        if Result then
          FState := usReady;
      finally
        FStateLock.Release;
      end;

      if not Result then
      begin
        if CancelRequested then
          SetState(usCancelled, 'Download cancelled')
        else
        begin
          ErrorMessage := 'Download failed';
          SetState(usFailed, ErrorMessage);
        end;
        CleanupTempFiles;
      end;

    except
      on E: Exception do
      begin
        ErrorMessage := 'Download error: ' + E.Message;
        SetState(usFailed, ErrorMessage);
        CleanupTempFiles;
        Result := False;
      end;
    end;
  finally
    FinishWorker;
  end;
  if Result and (FState = usReady) then
    NotifyState(usReady, 'Update ready to install');
end;

function RtlUpcaseUnicodeChar(SourceCharacter: WideChar): WideChar; stdcall;
  external 'ntdll.dll' name 'RtlUpcaseUnicodeChar';

function TUpdateEngine.ExtractUpdate(
  const ZipFile, DestPath: string; out ErrorMessage: string): Boolean;
const
  FileEntry = 'F';
  ExplicitDirectory = 'D';
  ImplicitDirectory = 'I';
  HexDigits = '0123456789ABCDEF';
  KeyCharsPerCodeUnit = 4;
type
  TPlannedEntry = record
    Name: string;
    Path: string;
    IsDirectory: Boolean;
    Size: UInt64;
    CompressedSize: UInt64;
    CRC: UInt32;
  end;
var
  ZipArchive: TZipFile;
  ZipCancellationObserver: TZipCancellationObserver;
  Entries: TArray<TPlannedEntry>;
  EntryName, EntryPath, ParentPath, RelativePath, CurrentKey, ParentKey,
    ExistingKind: string;
  I, J, Depth: Integer;
  PreflightCount: Integer;
  Header: TZipHeader;
  InputStream: TStream;
  OutputHandle: THandle;
  BytesRead, Written: Cardinal;
  Buffer: array[0..65535] of Byte;
  TotalUncompressed, DeclaredTotal, ActualEntryBytes, ArchiveBytes: UInt64;
  Paths: TDictionary<string, string>;
  IsDirectory: Boolean;
  Attr: DWORD;
  UnixMode, ActualCRC: UInt32;
  AvailableBytes, TotalBytes, TotalFreeBytes: UInt64;

  function OrdinalPathKey(const Path: string): string;
  var
    Index, Offset, CodeUnit: Integer;
  begin
    // The RTL comparer uses a linguistic equality test on some Delphi versions.
    // Encode the Windows ordinal uppercase form as invariant hex instead.
    SetLength(Result, Length(Path) * KeyCharsPerCodeUnit);
    Offset := 0;
    for Index := 1 to Length(Path) do
    begin
      CodeUnit := Ord(RtlUpcaseUnicodeChar(Path[Index]));
      Result[Offset + 1] := HexDigits[(CodeUnit shr 12) + 1];
      Result[Offset + 2] := HexDigits[((CodeUnit shr 8) and $F) + 1];
      Result[Offset + 3] := HexDigits[((CodeUnit shr 4) and $F) + 1];
      Result[Offset + 4] := HexDigits[(CodeUnit and $F) + 1];
      Inc(Offset, KeyCharsPerCodeUnit);
    end;
  end;

  procedure EnsureSafeDirectories(const Root, Target: string);
  var
    RootFull, TargetFull, RelativePath, CurrentPath, Part: string;
    K, PartStart: Integer;
    FileAttributes, ErrorCode: DWORD;
  begin
    RootFull := ExcludeTrailingPathDelimiter(TPath.GetFullPath(Root));
    TargetFull := ExcludeTrailingPathDelimiter(TPath.GetFullPath(Target));
    if (Length(TargetFull) = Length(RootFull)) and
       (CompareStringOrdinal(PChar(TargetFull), Length(TargetFull),
         PChar(RootFull), Length(RootFull), 1) = CSTR_EQUAL) then
    begin
      FileAttributes := GetFileAttributes(PChar(RootFull));
      if (FileAttributes = INVALID_FILE_ATTRIBUTES) or
         ((FileAttributes and FILE_ATTRIBUTE_DIRECTORY) = 0) or
         ((FileAttributes and FILE_ATTRIBUTE_REPARSE_POINT) <> 0) then
        raise EFileSystemException.Create('Invalid payload root directory');
      Exit;
    end;
    if (Length(TargetFull) <= Length(RootFull)) or
       (CompareStringOrdinal(PChar(Copy(TargetFull, 1, Length(RootFull))),
          Length(RootFull), PChar(RootFull), Length(RootFull), 1) <> CSTR_EQUAL) or
       (TargetFull[Length(RootFull) + 1] <> PathDelim) then
      raise EFileSystemException.Create('Extraction directory is outside the payload root');
    CurrentPath := RootFull;
    RelativePath := Copy(TargetFull, Length(RootFull) + 2, MaxInt);
    PartStart := 1;
    for K := 1 to Length(RelativePath) + 1 do
      if (K > Length(RelativePath)) or (RelativePath[K] = PathDelim) then
      begin
        Part := Copy(RelativePath, PartStart, K - PartStart);
        if Part = '' then
          raise EFileSystemException.Create('Invalid extraction directory path');
        CurrentPath := IncludeTrailingPathDelimiter(CurrentPath) + Part;
        FileAttributes := GetFileAttributes(PChar(CurrentPath));
        if FileAttributes = INVALID_FILE_ATTRIBUTES then
        begin
          ErrorCode := GetLastError;
          if (ErrorCode <> ERROR_FILE_NOT_FOUND) and
             (ErrorCode <> ERROR_PATH_NOT_FOUND) then
            RaiseLastOSError;
          if not Windows.CreateDirectory(PChar(CurrentPath), nil) and
             (GetLastError <> ERROR_ALREADY_EXISTS) then
            RaiseLastOSError;
          FileAttributes := GetFileAttributes(PChar(CurrentPath));
        end;
        if (FileAttributes = INVALID_FILE_ATTRIBUTES) or
           ((FileAttributes and FILE_ATTRIBUTE_DIRECTORY) = 0) or
           ((FileAttributes and FILE_ATTRIBUTE_REPARSE_POINT) <> 0) then
          raise EFileSystemException.Create('Reparse point or non-directory in extraction path');
        PartStart := K + 1;
      end;
  end;

begin
  Result := False;
  ErrorMessage := '';
  Paths := nil;
  ZipCancellationObserver := nil;
  try
    try
      Paths := TDictionary<string, string>.Create(TIStringComparer.Ordinal);
      ZipCancellationObserver := TZipCancellationObserver.Create(Self);
      if CancelRequested then
        raise EAbort.Create('ZIP extraction cancelled');
      ZipArchive := TZipFile.Create;
      try
        if not TFile.Exists(ZipFile) then
          raise EFileSystemException.Create('ZIP package does not exist');
        ArchiveBytes := TFile.GetSize(ZipFile);
        if (FConfig.MaxArchiveBytes <= 0) or
           (ArchiveBytes > UInt64(FConfig.MaxArchiveBytes)) then
          raise EFileSystemException.Create('ZIP archive exceeds the configured size limit');
        PreflightZipArchive(ZipFile, FConfig.MaxArchiveBytes,
          FConfig.MaxArchiveEntryCount, PreflightCount);
        ZipArchive.Open(ZipFile, zmRead);
        ZipArchive.OnProgress := ZipCancellationObserver.OnProgress;
        if ZipArchive.FileCount <> PreflightCount then
          raise EFileSystemException.Create('ZIP entry count changed after preflight');
        if ZipArchive.FileCount = 0 then
          raise EFileSystemException.Create('Empty ZIP archives are not valid updates');
        if (FConfig.MaxArchiveTotalUncompressedBytes <= 0) or
           (FConfig.MaxArchiveSingleEntryBytes <= 0) or
           (FConfig.MaxArchivePathDepth <= 0) or
           (FConfig.MaxArchivePathLength <= 0) or
           (FConfig.MaxArchiveExpansionRatio <= 0) then
          raise EFileSystemException.Create('ZIP extraction limits are invalid');

        SetLength(Entries, ZipArchive.FileCount);
        DeclaredTotal := 0;
        // Validate the complete central directory before creating any payload.
        for I := 0 to ZipArchive.FileCount - 1 do
        begin
          if CancelRequested then
            raise EAbort.Create('ZIP extraction cancelled');
          EntryName := ZipArchive.FileNames[I];
          if not IsSafeZipEntryPath(DestPath, EntryName, EntryPath) then
            raise EFileSystemException.CreateFmt(
              'Unsafe ZIP entry path rejected: "%s"', [EntryName]);
          Header := ZipArchive.FileInfo[I];
          if (Header.Flag and 1) <> 0 then
            raise EFileSystemException.Create('Encrypted ZIP entries are unsupported');
          if not (Header.CompressionMethod in [0, 8]) then
            raise EFileSystemException.Create('Unsupported ZIP compression method');
          IsDirectory := (EntryName[Length(EntryName)] = '/') or
            (EntryName[Length(EntryName)] = '\');
          if (Header.ExternalAttributes and FILE_ATTRIBUTE_REPARSE_POINT) <> 0 then
            raise EFileSystemException.Create('ZIP links and reparse-point attributes are unsupported');
          if (Header.MadeByVersion shr 8) = 0 then
          begin
            if (Header.ExternalAttributes and FILE_ATTRIBUTE_DEVICE) <> 0 then
              raise EFileSystemException.Create('ZIP links and device attributes are unsupported');
            if ((Header.ExternalAttributes and FILE_ATTRIBUTE_DIRECTORY) <> 0) <> IsDirectory then
              raise EFileSystemException.Create('ZIP directory metadata does not match its entry name');
          end;
          if (Header.MadeByVersion shr 8) = 3 then
          begin
            UnixMode := (Header.ExternalAttributes shr 16) and $F000;
            if not ((UnixMode = 0) or (UnixMode = $8000) or (UnixMode = $4000)) or
               ((UnixMode = $4000) and not IsDirectory) or
               ((UnixMode = $8000) and IsDirectory) then
              raise EFileSystemException.Create('Unsupported ZIP Unix entry type');
          end;
          // Preflight already rejected ZIP64 fields and extensions.
          if IsDirectory and
             ((Header.UncompressedSize <> 0) or (Header.CompressedSize <> 0)) then
            raise EFileSystemException.Create('ZIP directory entries must not contain data');
          if (Header.UncompressedSize > UInt64(FConfig.MaxArchiveSingleEntryBytes)) or
             (Header.UncompressedSize > UInt64(FConfig.MaxArchiveTotalUncompressedBytes) - DeclaredTotal) then
            raise EFileSystemException.Create('ZIP uncompressed size limit exceeded');
          Inc(DeclaredTotal, Header.UncompressedSize);
          if (Header.UncompressedSize > 0) and
             ((Header.CompressedSize = 0) or
              (((Header.UncompressedSize - 1) div Header.CompressedSize) + 1 >
               UInt64(FConfig.MaxArchiveExpansionRatio))) then
            raise EFileSystemException.Create('ZIP expansion ratio limit exceeded');

          Depth := 1;
          for J := 1 to Length(EntryName) do
            if EntryName[J] in ['/', '\'] then
              Inc(Depth);
          if IsDirectory then
            Dec(Depth);
          if (Depth > FConfig.MaxArchivePathDepth) or
             ((Length(EntryName) - Ord(IsDirectory)) > FConfig.MaxArchivePathLength) then
            raise EFileSystemException.Create('ZIP entry path exceeds configured limits');
          RelativePath := ExcludeTrailingPathDelimiter(
            StringReplace(EntryName, '/', '\', [rfReplaceAll]));
          CurrentKey := OrdinalPathKey(RelativePath);

          if Paths.TryGetValue(CurrentKey, ExistingKind) then
          begin
            if ExistingKind <> ImplicitDirectory then
              raise EFileSystemException.CreateFmt('Duplicate ZIP destination: "%s"', [EntryName]);
            if not IsDirectory then
              raise EFileSystemException.Create('ZIP file entry conflicts with child entries');
          end;
          Paths.AddOrSetValue(CurrentKey, IfThen(IsDirectory, ExplicitDirectory, FileEntry));

          ParentPath := ExtractFileDir(RelativePath);
          while (ParentPath <> '.') and (ParentPath <> '') do
          begin
            ParentKey := Copy(CurrentKey, 1, Length(ParentPath) * KeyCharsPerCodeUnit);
            if not Paths.TryGetValue(ParentKey, ExistingKind) then
              Paths.Add(ParentKey, ImplicitDirectory)
            else if ExistingKind = FileEntry then
              raise EFileSystemException.Create('ZIP file entry conflicts with a parent directory');
            ParentPath := ExtractFileDir(ParentPath);
          end;
          Entries[I].Name := EntryName;
          Entries[I].Path := EntryPath;
          Entries[I].IsDirectory := IsDirectory;
          Entries[I].Size := Header.UncompressedSize;
          Entries[I].CompressedSize := Header.CompressedSize;
          Entries[I].CRC := Header.CRC32;
        end;

        {$IFDEF MSWINDOWS}
        if CancelRequested then
          raise EAbort.Create('ZIP extraction cancelled');
        if not IsPathWithoutReparsePoints(ExtractFileDir(DestPath)) then
          raise EFileSystemException.Create(
            'Extraction parent contains a missing or redirected path component');
        if not GetDiskFreeSpaceEx(PChar(ExtractFileDir(DestPath)),
          @AvailableBytes, @TotalBytes, @TotalFreeBytes) or
           (AvailableBytes < DeclaredTotal) then
          raise EFileSystemException.Create('Insufficient disk space for ZIP extraction');
        if not CreatePrivateUpdateDirectory(DestPath) then
          raise EFileSystemException.CreateFmt(
            'Could not create private update directory "%s" (Windows error %d)',
            [DestPath, GetLastError]);
        if not IsPathWithoutReparsePoints(DestPath) then
          raise EFileSystemException.Create('Extraction root contains a reparse point');
        {$ELSE}
        TDirectory.CreateDirectory(DestPath);
        {$ENDIF}
        TotalUncompressed := 0;
        for I := 0 to High(Entries) do
        begin
          if CancelRequested then
            raise EAbort.Create('ZIP extraction cancelled');
          EntryPath := Entries[I].Path;
          ParentPath := ExtractFileDir(EntryPath);
          if not Entries[I].IsDirectory then
          begin
            // Create missing parents one component at a time and reject any
            // reparse-point path observed before and after creation.
            EnsureSafeDirectories(DestPath, ParentPath);
  {$IFDEF VITTIX_TEST_LOOPBACK}
            if Assigned(FOnZipBeforeCreateForTests) then
              FOnZipBeforeCreateForTests(Self);
  {$ENDIF}
            // Recheck immediately before opening the destination. This narrows
            // the path-based race window; it does not eliminate same-identity
            // replacement after this check.
            if not IsPathWithoutReparsePoints(DestPath) or
               not IsPathWithoutReparsePoints(ParentPath) then
              raise EFileSystemException.Create(
                'Extraction path changed or contains a reparse point');
            OutputHandle := CreateFile(PChar(EntryPath), GENERIC_WRITE, 0, nil,
              CREATE_NEW, FILE_ATTRIBUTE_NORMAL or FILE_FLAG_OPEN_REPARSE_POINT, 0);
            if OutputHandle = INVALID_HANDLE_VALUE then
              RaiseLastOSError;
            InputStream := nil;
            ActualEntryBytes := 0;
            ActualCRC := crc32(0, nil, 0);
            try
              ZipArchive.Read(I, InputStream, Header);
              repeat
                if CancelRequested then
                  raise EAbort.Create('ZIP extraction cancelled');
                BytesRead := InputStream.Read(Buffer, SizeOf(Buffer));
                if BytesRead = 0 then
                  Break;
  {$IFDEF VITTIX_TEST_LOOPBACK}
                if Assigned(FOnZipOutputForTests) then
                  FOnZipOutputForTests(Self);
  {$ENDIF}
                if CancelRequested then
                  raise EAbort.Create('ZIP extraction cancelled');
                if (UInt64(BytesRead) > UInt64(FConfig.MaxArchiveSingleEntryBytes) - ActualEntryBytes) or
                   (UInt64(BytesRead) > UInt64(FConfig.MaxArchiveTotalUncompressedBytes) - TotalUncompressed) then
                  raise EFileSystemException.Create('ZIP streamed output limit exceeded');
                ActualCRC := crc32(ActualCRC, @Buffer[0], BytesRead);
                Inc(ActualEntryBytes, BytesRead);
                Inc(TotalUncompressed, BytesRead);
                if not WriteFile(OutputHandle, Buffer, BytesRead, Written, nil) or
                   (Written <> BytesRead) then
                  RaiseLastOSError;
              until False;
              if ActualEntryBytes <> Entries[I].Size then
                raise EFileSystemException.Create('ZIP entry size did not match its header');
              if ActualCRC <> Entries[I].CRC then
                raise EFileSystemException.Create('ZIP entry CRC did not match its header');
            finally
              InputStream.Free;
              CloseHandle(OutputHandle);
            end;
          end
          else
          begin
            EnsureSafeDirectories(DestPath, EntryPath);
            Attr := GetFileAttributes(PChar(EntryPath));
            if (Attr = INVALID_FILE_ATTRIBUTES) or ((Attr and FILE_ATTRIBUTE_REPARSE_POINT) <> 0) or
               ((Attr and FILE_ATTRIBUTE_DIRECTORY) = 0) then
              raise EFileSystemException.Create('Unsafe ZIP directory destination');
          end;
  {$IFDEF VITTIX_TEST_LOOPBACK}
          if Assigned(FOnZipEntryCompleteForTests) then
            FOnZipEntryCompleteForTests(Self);
  {$ENDIF}
        end;
  {$IFDEF VITTIX_TEST_LOOPBACK}
        if Assigned(FOnZipBeforeCompleteForTests) then
          FOnZipBeforeCompleteForTests(Self);
  {$ENDIF}
        if CancelRequested then
          raise EAbort.Create('ZIP extraction cancelled');
        Result := True;
      finally
        ZipArchive.Free;
      end;

    except
      on E: Exception do
      begin
        ErrorMessage := 'Extraction failed: ' + E.Message;
        SetState(usFailed, ErrorMessage);
        Result := False;
      end;
    end;
  finally
    ZipCancellationObserver.Free;
    Paths.Free;
  end;
end;

function TUpdateEngine.IsSafeToApply: Boolean;
begin
  Result :=
    (FDownloadedFile <> '') and
    TFile.Exists(FDownloadedFile);
end;

function TUpdateEngine.ApplyUpdate: Boolean;
var
  ErrorMessage: string;
begin
  Result := ApplyUpdate(ErrorMessage);
end;

function TUpdateEngine.ApplyUpdate(out ErrorMessage: string): Boolean;
var
  TerminateAction: TThreadProcedure;
begin
  Result := False;
  ErrorMessage := '';

  FStateLock.Acquire;
  try
    if FWorkerActive or (FState <> usReady) or not IsSafeToApply then
      Exit;
    PrepareCancellation;
    FWorkerActive := True;
    FState := usExtracting;
  finally
    FStateLock.Release;
  end;

  try
    NotifyState(usExtracting, 'Extracting update...');

    try
      FExtractPath := GetTempExtractPath;

      if not ExtractUpdate(FDownloadedFile, FExtractPath, ErrorMessage) then
      begin
        CleanupTempFiles;
        Exit;
      end;

      FStateLock.Acquire;
      try
        if CancelRequested then
        begin
          CleanupTempFiles;
          Exit;
        end;
        FState := usApplying;
      finally
        FStateLock.Release;
      end;
      NotifyState(usApplying, 'Installing update...');

  {$IFDEF MSWINDOWS}
      Result := ApplyUpdateWindows(FExtractPath);
  {$ELSE}
      raise EUpdaterException.Create(
        'VittixAutoUpdater is not supported on this platform (Windows only)');
  {$ENDIF}

      if Result then
      begin
  {$IFDEF MSWINDOWS}
        // The helper owns the private extracted tree after it is launched.
        // Prevent Destroy/CleanupTempFiles from racing its copy.
        FExtractPath := '';
        FDownloadedFile := '';
        FStagingPath := '';
        FStagingBase := '';
  {$ENDIF}
        // The helper reports the real outcome on the next start; see
        // TakePreviousApplyResult.
        SetState(usComplete, 'Installing update after the application closes...');
  {$IFDEF MSWINDOWS}
        if FRestartAfterInstall then
        begin
          if Assigned(FOnRestartRequired) then
            FOnRestartRequired(Self)
          else if GetCurrentThreadId = MainThreadID then
          begin
            if Assigned(Application) then
              Application.Terminate
            else
              ExitProcess(0);
          end
          else
          begin
            TerminateAction := procedure
              begin
                if Assigned(Application) then
                  Application.Terminate
                else
                  ExitProcess(0);
              end;
            TThread.Synchronize(nil, TerminateAction);
          end;
        end;
  {$ENDIF}
      end
      else
      begin
        ErrorMessage := 'Failed to apply update';
        SetState(usFailed, ErrorMessage);
        CleanupTempFiles;
      end;

    except
      on E: Exception do
      begin
        ErrorMessage := E.Message;
        SetState(usFailed, 'Update error: ' + ErrorMessage);
        CleanupTempFiles;
        Result := False;
      end;
    end;
  finally
    FinishWorker;
  end;
end;

{$IFDEF MSWINDOWS}
function TUpdateEngine.ApplyUpdateWindows(
  const SourcePath: string): Boolean;
var
  BatchFile: string;
  UpdateFiles, PayloadFiles: TArray<string>;
  I, SourcePrefixLength: Integer;
  UpdateFile, Destination, ExistingPath: string;
  AppExe, NewExe, AppDir, ErrorMsg, ResultKey, TargetVersion: string;
  TempName: array[0..MAX_PATH] of Char;
  CanWriteAppDir: Boolean;
  BackupAttributes: DWORD;
begin
  AppExe := ParamStr(0);
  if not CheckRunningInstallLocation(ErrorMsg) then
    raise EFileSystemException.Create(ErrorMsg);
  BackupAttributes := GetFileAttributes(PChar(AppExe + '.old'));
  if (BackupAttributes <> INVALID_FILE_ATTRIBUTES) and
     ((BackupAttributes and (FILE_ATTRIBUTE_DIRECTORY or FILE_ATTRIBUTE_REPARSE_POINT)) <> 0) then
    raise EFileSystemException.Create('Executable backup path is not a regular file');
  NewExe :=
    IncludeTrailingPathDelimiter(SourcePath) +
    ExtractFileName(AppExe);

  if not TFile.Exists(NewExe) then
    Exit(False);

  UpdateFiles := TDirectory.GetFiles(SourcePath, '*', TSearchOption.soAllDirectories);
  if FConfig.VerifyAuthenticode then
  begin
    for UpdateFile in UpdateFiles do
      if RequiresAuthenticodeVerification(UpdateFile) and
         not VerifyAuthenticodeFilePinned(UpdateFile,
           FConfig.PinnedPublisherThumbprints,
           FConfig.CheckAuthenticodeRevocation) then
        raise EUpdaterException.CreateFmt(
          'Authenticode, revocation, or publisher pin verification failed: %s',
          [UpdateFile]);
  end;

  AppDir := ExcludeTrailingPathDelimiter(ExtractFilePath(AppExe));

  BatchFile := IncludeTrailingPathDelimiter(ExtractFileDir(SourcePath)) +
    'apply.cmd';

  SourcePrefixLength := Length(IncludeTrailingPathDelimiter(SourcePath));
  SetLength(PayloadFiles, Length(UpdateFiles));
  for I := 0 to High(UpdateFiles) do
  begin
    PayloadFiles[I] := Copy(UpdateFiles[I], SourcePrefixLength + 1, MaxInt);
    if not IsSafeZipEntryPath(AppDir, PayloadFiles[I], Destination) then
      raise EFileSystemException.CreateFmt('Unsafe install destination: %s', [PayloadFiles[I]]);
    ExistingPath := Destination;
    while (GetFileAttributes(PChar(ExistingPath)) = INVALID_FILE_ATTRIBUTES) and
          (GetLastError in [ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND]) and
          not SameText(ExistingPath, AppDir) do
      ExistingPath := ExtractFileDir(ExistingPath);
    if not IsPathWithoutReparsePoints(ExistingPath) then
      raise EFileSystemException.CreateFmt('Unsafe install destination: %s', [Destination]);
    // An entry such as MYAPP~1.EXE could name the running executable or
    // another protected file without matching its long name.
    if UsesShortNameAlias(AppDir, ExistingPath) then
      raise EFileSystemException.CreateFmt(
        'Install destination uses a short (8.3) file name: %s', [PayloadFiles[I]]);
  end;

  CanWriteAppDir := GetTempFileName(
    PChar(IncludeTrailingPathDelimiter(AppDir)), 'vau', 0, TempName) <> 0;
  if CanWriteAppDir then
    DeleteFile(TempName);

  if not CanWriteAppDir then
    raise EFileSystemException.Create(
      'Install location not writable; a signed elevated helper is required');

  if not CreateExclusiveStagingFile(BatchFile) then
    raise EFileSystemException.CreateFmt(
      'Could not exclusively create update helper "%s" (Windows error %d)',
      [BatchFile, GetLastError]);

  if FDownloadedVersion.IsValid then
    TargetVersion := FDownloadedVersion.ToString
  else
    TargetVersion := '';
  ResultKey := ApplyResultKeyName(AppExe);
  TFile.WriteAllBytes(BatchFile, TEncoding.UTF8.GetBytes(
    BuildApplyScript(AppExe, SourcePath, AppDir, PayloadFiles,
      FConfig.PreserveFiles, GetCurrentProcessId,
      ApplyHelperExitTimeoutSeconds, ResultKey, TargetVersion)));
  // Do not let an older outcome be mistaken for this attempt's.
  DeleteApplyResult(ResultKey);
  // A helper that died holding the lock would otherwise block every update.
  ClearStaleApplyLock(AppExe, StaleApplyLockSeconds);

  // TODO: replace this non-elevated batch with a dedicated signed helper.
  if ShellExecute(0, 'open',
    PChar(BatchFile), nil, nil, SW_HIDE) <= 32 then
    Exit(False);
  Result := True;
end;
{$ENDIF}

function TUpdateEngine.CancelLocked: Boolean;
begin
  Result := FState in [usChecking, usDownloading, usExtracting];
  if Result then
  begin
    TInterlocked.Exchange(FCancelRequested, 1);
    TInterlocked.Increment(FCheckOperationGeneration);
    FNetwork.CancelCurrentOperation;
    FState := usCancelled;
  end;
end;

procedure TUpdateEngine.Cancel;
var
  Changed: Boolean;
begin
  FStateLock.Acquire;
  try
    Changed := CancelLocked;
  finally
    FStateLock.Release;
  end;
  if Changed then
    NotifyState(usCancelled, 'Update cancelled');
end;

procedure TUpdateEngine.CompleteResetLocked;
begin
  CleanupTempFiles;
  FLastManifest := TUpdateManifest.Empty;
  FResetPending := False;
  if not Assigned(FCheckThread) or FCheckThread.Finished then
    PrepareCancellation;
  FState := usIdle;
end;

procedure TUpdateEngine.FinishWorker;
var
  WasReset: Boolean;
begin
  FStateLock.Acquire;
  try
    FWorkerActive := False;
    WasReset := FResetPending;
    if WasReset then
      CompleteResetLocked;
  finally
    FStateLock.Release;
  end;
  if WasReset then
    NotifyState(usIdle, 'Ready to check for updates');
end;

function RollbackExecutable(const CurrentExe: string): Boolean;
var
  BackupExe, AsideExe: string;
begin
  Result := False;
{$IFDEF MSWINDOWS}
  BackupExe := CurrentExe + '.old';
  if not FileExists(BackupExe) then
    Exit;

  AsideExe := CurrentExe + '.' + TPath.GetRandomFileName;
  if not MoveFile(PChar(CurrentExe), PChar(AsideExe)) then
    Exit;

  if MoveFile(PChar(BackupExe), PChar(CurrentExe)) then
  begin
    SysUtils.DeleteFile(AsideExe);
    Exit(True);
  end;

  // Restore the original name when promotion of the previous version fails.
  // If an external filesystem failure prevents restoration, retain the file.
  MoveFile(PChar(AsideExe), PChar(CurrentExe));
{$ENDIF}
end;

function TUpdateEngine.Rollback: Boolean;
begin
  Result := RollbackExecutable(ParamStr(0));
end;

procedure TUpdateEngine.Reset;
var
  Deferred, Cancelled: Boolean;
begin
  FStateLock.Acquire;
  try
    Cancelled := CancelLocked;
    Deferred := FWorkerActive;
    if Deferred then
      FResetPending := True
    else
      CompleteResetLocked;
  finally
    FStateLock.Release;
  end;
  if not Deferred then
    NotifyState(usIdle, 'Ready to check for updates')
  else if Cancelled then
    NotifyState(usCancelled, 'Update cancelled');
end;

// Compatibility function implementation
function GetTempDir: string;
begin
  Result := TPath.GetTempPath;
end;

// Simple manual file enumeration - guaranteed compatibility
procedure GetAllFiles(const Directory: string; Files: TStringList);

  procedure EnumFiles(const Dir: string);
  var
    SR: TSearchRec;
    Path: string;
    Dirs: TStringList;
    I: Integer;
  begin
    Path := IncludeTrailingPathDelimiter(Dir);
    Dirs := TStringList.Create;
    try
      // Collect all entries first
      if SysUtils.FindFirst(Path + '*.*', faAnyFile, SR) = 0 then
      try
        repeat
          if (SR.Name <> '.') and (SR.Name <> '..') then
          begin
            if (SR.Attr and faDirectory) = 0 then
              Files.Add(Path + SR.Name)  // It's a file
            else
              Dirs.Add(Path + SR.Name);  // It's a directory
          end;
        until SysUtils.FindNext(SR) <> 0;
      finally
        SysUtils.FindClose(SR);
      end;

      // Recurse into directories
      for I := 0 to Dirs.Count - 1 do
        EnumFiles(Dirs[I]);
    finally
      Dirs.Free;
    end;
  end;

begin
  EnumFiles(Directory);
end;

end.
