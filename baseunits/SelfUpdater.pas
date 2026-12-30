unit SelfUpdater;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, httpsendthread, FMDOptions, StatusBarDownload, process,
  Controls, Dialogs, Forms;

type

  { TSelfUpdaterThread }

  TSelfUpdaterThread = class(TStatusBarDownload)
  private
    FFailedMessage: String;
  protected
    procedure HTTPRedirected(const AHTTP: THTTPSendThread; const URL: String);
  protected
    procedure SyncStart;
    procedure SyncFinal;
    procedure SyncShowFailed;
    procedure SyncFinishRestart;
    procedure ProceedUpdate;
{$IFDEF UNIX}
    procedure LinuxExecute;
    procedure LinuxProceedUpdate;
{$ENDIF}
    procedure Execute; override;
  public
    UpdateURL: String;
    NewVersionString: String;
    Filename: String;
    DownloadSuccess: Boolean;
    constructor Create;
    destructor Destroy; override;
  end;

resourcestring
  RS_Downloading = 'Downloading new version %s';
  RS_FailedTitle = 'Failed';
  RS_FailedDownload = 'Failed to download new version %s'#13#10#13#10'%d %s';
  RS_FailedToSave = 'Failed to save %s';
  RS_MissingFile = 'Missing %s';
  RS_FailedExtract = 'Failed to extract %s, exitstatus = %d';
  RS_ButtonCancel = 'Abort';
  RS_FinishRestartTitle = 'Download finished';
  RS_FinishRestart = 'Download update package finished, restart to proceed?';

implementation

uses FMDVars, frmMain, frmCustomMessageDlg{$IFDEF UNIX}, BaseUnix, FileUtil{$ENDIF};

{ TSelfUpdaterThread }

procedure TSelfUpdaterThread.HTTPRedirected(const AHTTP: THTTPSendThread;
  const URL: String);
begin
  UpdateStatusText(Format(RS_Downloading, [URL]));
end;

procedure TSelfUpdaterThread.SyncStart;
begin
  SelfUpdaterThread := Self;
end;

procedure TSelfUpdaterThread.SyncFinal;
begin
  SelfUpdaterThread := nil;
end;

procedure TSelfUpdaterThread.SyncShowFailed;
begin
  CenteredMessageDlg(MainForm, RS_FailedTitle, FFailedMessage, mtError, [mbOK], 0);
end;

procedure TSelfUpdaterThread.SyncFinishRestart;
begin
  if CenteredMessageDlg(MainForm, RS_FinishRestartTitle, RS_FinishRestart, mtConfirmation,
    mbYesNo, 0) = mrYes then
  begin
    ProceedUpdate;
  end;
end;

procedure TSelfUpdaterThread.ProceedUpdate;
begin
{$IFDEF UNIX}
  LinuxProceedUpdate;
  Exit;
{$ENDIF}
  if not DownloadSuccess then Exit;
  if FileExists(OLD_CURRENT_UPDATER_EXE) then
    DeleteFile(OLD_CURRENT_UPDATER_EXE);
  if FileExists(CURRENT_UPDATER_EXE) then
    RenameFile(CURRENT_UPDATER_EXE, OLD_CURRENT_UPDATER_EXE);
  if FileExists(OLD_CURRENT_UPDATER_EXE) then
  begin
    with TProcess.Create(nil) do
      try
        InheritHandles := False;
        CurrentDirectory := FMD_DIRECTORY;
        Executable := OLD_CURRENT_UPDATER_EXE;
        Parameters.Add(Application.ExeName);
        Parameters.Add(CURRENT_ZIP_EXE);
        Parameters.Add(Self.Filename);
        Parameters.Add(FMD_DIRECTORY);
        Execute;
      finally
        Free;
      end;
    DoAfterFMD := DO_UPDATE;
    FormMain.tmExitCommand.Interval := 32;
    FormMain.tmExitCommand.Enabled := True;
  end
  else
    FFailedMessage := Format(RS_MissingFile, [OLD_CURRENT_UPDATER_EXE]);
end;


{$IFDEF UNIX}
{ Linux self-update: the update package is the release AppImage from the
  port repo (latest_version.json -> x86_64-linux). Download it to the XDG
  cache, verify it looks like an ELF/AppImage, then either replace the
  running AppImage in place ($APPIMAGE) or save it to ~/Downloads for
  package installs, launch it, and close this instance. }
procedure TSelfUpdaterThread.LinuxExecute;
var
  Dir, Name: String;
  Magic: array[0..3] of Byte;
begin
  DownloadSuccess := False;
  if UpdateURL = '' then
    Exit;
  try
    UpdateStatusText(Format(RS_Downloading, [UpdateURL]));
    if HTTP.GET(UpdateURL) and (HTTP.ResultCode < 300) then
    begin
      if HTTP.Document.Size < 1024 * 1024 then
      begin
        FFailedMessage := Format(RS_FailedDownload,
          [NewVersionString, HTTP.ResultCode, 'suspiciously small download']);
        Exit;
      end;
      HTTP.Document.Position := 0;
      HTTP.Document.ReadBuffer(Magic, 4);
      if not ((Magic[0] = $7F) and (Magic[1] = Ord('E')) and
              (Magic[2] = Ord('L')) and (Magic[3] = Ord('F'))) then
      begin
        FFailedMessage := Format(RS_FailedDownload,
          [NewVersionString, HTTP.ResultCode, 'not an AppImage (bad magic)']);
        Exit;
      end;
      Name := ExtractFileName(UpdateURL);
      if Pos('?', Name) > 0 then
        Name := Copy(Name, 1, Pos('?', Name) - 1);
      if Name = '' then
        Name := 'FMD2-update.AppImage';
      Dir := XDGCacheRoot + 'update' + PathDelim;
      ForceDirectories(Dir);
      Filename := Dir + Name;
      if FileExists(Filename) then
        DeleteFile(Filename);
      HTTP.Document.SaveToFile(Filename);
      fpChmod(PChar(Filename), &755);
      DownloadSuccess := FileExists(Filename);
      if not DownloadSuccess then
        FFailedMessage := Format(RS_FailedToSave, [Filename]);
    end
    else
      FFailedMessage := Format(RS_FailedDownload, [NewVersionString,
        HTTP.ResultCode, HTTP.ResultString]);
  except
    on E: Exception do
      FFailedMessage := E.Message;
  end;
end;

procedure TSelfUpdaterThread.LinuxProceedUpdate;
var
  AppImagePath, Target, Backup: String;

  function MoveFile(const Src, Dst: String): Boolean;
  begin
    Result := RenameFile(Src, Dst);
    if not Result then
      Result := CopyFile(Src, Dst, [cffOverwriteFile]) and DeleteFile(Src);
  end;

begin
  if not DownloadSuccess then Exit;
  AppImagePath := GetEnvironmentVariable('APPIMAGE');
  if (AppImagePath <> '') and FileExists(AppImagePath) then
  begin
    // running as an AppImage: replace it in place, keep one backup
    Backup := AppImagePath + '.old';
    if FileExists(Backup) then
      DeleteFile(Backup);
    if not RenameFile(AppImagePath, Backup) then
    begin
      FFailedMessage := Format(RS_FailedToSave, [AppImagePath]);
      SyncShowFailed;
      Exit;
    end;
    if not MoveFile(Filename, AppImagePath) then
    begin
      RenameFile(Backup, AppImagePath); // roll back
      FFailedMessage := Format(RS_FailedToSave, [AppImagePath]);
      SyncShowFailed;
      Exit;
    end;
    Target := AppImagePath;
  end
  else
  begin
    // package install (/usr): cannot replace in place; put the new
    // AppImage in ~/Downloads and launch that
    Target := IncludeTrailingPathDelimiter(GetEnvironmentVariable('HOME')) +
      'Downloads' + PathDelim + ExtractFileName(Filename);
    ForceDirectories(ExtractFilePath(Target));
    if not MoveFile(Filename, Target) then
    begin
      FFailedMessage := Format(RS_FailedToSave, [Target]);
      SyncShowFailed;
      Exit;
    end;
  end;
  fpChmod(PChar(Target), &755);
  with TProcess.Create(nil) do
    try
      InheritHandles := False;
      Options := [poDetached];
      Executable := Target;
      Execute;
    finally
      Free;
    end;
  DoAfterFMD := DO_UPDATE;
  FormMain.tmExitCommand.Interval := 32;
  FormMain.tmExitCommand.Enabled := True;
end;
{$ENDIF}

procedure TSelfUpdaterThread.Execute;
begin
{$IFDEF UNIX}
  LinuxExecute;
  Exit;
{$ENDIF}
  DownloadSuccess := False;
  if UpdateURL = '' then
    Exit;
  try
    UpdateStatusText(Format(RS_Downloading, [UpdateURL]));
    if HTTP.GET(UpdateURL) and (HTTP.ResultCode < 300) then
    begin
      DownloadSuccess := True;
      Filename := FMD_DIRECTORY + UPDATE_PACKAGE_NAME;
      if FileExists(Filename) then
        DeleteFile(Filename);
      if not FileExists(Filename) then
        HTTP.Document.SaveToFile(Filename);

      if FileExists(Filename) then
        DeleteFile(Filename);
      if not FileExists(Filename) then
      begin
        HTTP.Document.SaveToFile(Filename);
        if not FileExists(Filename) then
        begin
          FFailedMessage := Format(RS_FailedToSave, [Filename]);
          DownloadSuccess := False;
        end;
      end
      else
      begin
        FFailedMessage := Format(RS_FailedToSave, [Filename]);
        DownloadSuccess := False;
      end;

      if DownloadSuccess and (not FileExists(CURRENT_ZIP_EXE)) then
      begin
        FFailedMessage := Format(RS_MissingFile, [CURRENT_ZIP_EXE]);
        DownloadSuccess := False;
      end;
    end
    else
      FFailedMessage := Format(RS_FailedDownload, [NewVersionString,
        HTTP.ResultCode, HTTP.ResultString]);
  except
    on E: Exception do
      FFailedMessage := E.Message;
  end;
end;

constructor TSelfUpdaterThread.Create;
begin
  inherited Create(True, FormMain, FormMain.IconList, 24);
  FFailedMessage := '';
  HTTP.OnRedirected := @HTTPRedirected;
  Synchronize(@SyncStart);
end;

destructor TSelfUpdaterThread.Destroy;
begin
  if (not Terminated) and (FFailedMessage <> '') then
    Synchronize(@SyncShowFailed)
  else
  if DownloadSuccess then
    Synchronize(@SyncFinishRestart);
  Synchronize(@SyncFinal);
  inherited Destroy;
end;

end.
