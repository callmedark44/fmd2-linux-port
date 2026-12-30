unit uBackupSettings;

{$mode objfpc}{$H+}

interface

uses
  Classes,SysUtils,FileUtil,LazFileUtils,Process,MultiLog;

function GetBackupTodayFileName:String;
procedure DoBackupToday;
procedure WriteBackupToFile(const AFileName:String);

var
  BackupLimit:Integer=7;

implementation

uses FMDOptions{$IFDEF UNIX},BaseUnix{$ENDIF};

var
  // set on the GUI thread in WriteBackupToFile, cleared by the backup
  // thread when it finishes; stops the hourly timer from starting a
  // second backup (same temp archive name) while one is still running
  BackupInProgress:Boolean=False;

function GetBackupTodayFileName:String;
begin
  Result:=BACKUP_FOLDER+BACKUP_FILE_PREFIX+FormatDateTime('yyyymmdd',Now)+'.'+BACKUP_FILE_EXT;
end;

procedure DoBackupToday;
var
  bfile:String;
  blist:TStringList;
  i:Integer;
begin
  bfile:=GetBackupTodayFileName;
  if not FileExists(bfile) then
  begin
    WriteBackupToFile(bfile);
    blist:=TStringList.Create;
    try
      blist.Sorted:=False;
      FindAllFiles(blist,BACKUP_FOLDER,BACKUP_FILE_PREFIX+'*.'+BACKUP_FILE_EXT,False,faAnyFile);
      blist.Sort;
      if blist.Count>BackupLimit-1 then
        for i:=0 to blist.Count-BackupLimit do
          DeleteFile(blist[i]);
    finally
      blist.Free;
    end;
  end;
end;

function CleanPath(const s:String):String;
begin
  Result:=StringReplace(s,FMD_DIRECTORY,'',[]);
end;

function ZipExeAvailable:Boolean;
begin
  if ExtractFilePath(CURRENT_ZIP_EXE)<>'' then
    Result:=FileExists(CURRENT_ZIP_EXE)
  else
    Result:=FindDefaultExecutablePath(CURRENT_ZIP_EXE)<>'';
end;

type
  // Runs 7z off the GUI thread (poWaitOnExit here is fine), then renames
  // the temp archive into place only on success. A failed/partial backup
  // therefore never creates today's file, so the next hourly
  // DoBackupToday retries instead of being blocked for the whole day.
  TBackupThread=class(TThread)
  private
    FExe:String;
    FWorkDir:String;
    FParams:TStringList;
    FTmpArchive:String;
    FFinalArchive:String;
    FStageDir:String;
  protected
    procedure Execute;override;
  public
    constructor Create(const AExe,AWorkDir,ATmpArchive,AFinalArchive,
      AStageDir:String;AParams:TStringList);
    destructor Destroy;override;
  end;

constructor TBackupThread.Create(const AExe,AWorkDir,ATmpArchive,
  AFinalArchive,AStageDir:String;AParams:TStringList);
begin
  inherited Create(True);
  FreeOnTerminate:=True;
  FExe:=AExe;
  FWorkDir:=AWorkDir;
  FTmpArchive:=ATmpArchive;
  FFinalArchive:=AFinalArchive;
  FStageDir:=AStageDir;
  FParams:=AParams; // takes ownership
end;

destructor TBackupThread.Destroy;
begin
  FParams.Free;
  inherited Destroy;
end;

procedure TBackupThread.Execute;
var
  ok:Boolean;
  status:Integer;
begin
  ok:=False;
  status:=-1;
  try
    with TProcess.Create(nil) do try
      Executable:=FExe;
      CurrentDirectory:=FWorkDir;
      Options:=Options+[poWaitOnExit];
      {$IFDEF WINDOWS}
      Options:=Options+[poNewConsole];
      {$ENDIF}
      ShowWindow:=swoHIDE;
      Parameters.Assign(FParams);
      Execute;
      status:=ExitStatus;
      ok:=(status=0) and FileExists(FTmpArchive);
    finally
      Free;
    end;
  except
    on E:Exception do
      Logger.SendError('Backup failed to run '+FExe+': '+E.Message);
  end;
  try
    if ok then
    begin
      if FileExists(FFinalArchive) then
        DeleteFile(FTmpArchive) // someone else already made today's backup
      else if not RenameFile(FTmpArchive,FFinalArchive) then
      begin
        Logger.SendError('Backup: could not rename '+FTmpArchive+' to '+
          FFinalArchive);
        DeleteFile(FTmpArchive);
      end;
    end
    else
    begin
      if status<>-1 then
        Logger.SendError('Backup: '+FExe+' exited with status '+
          IntToStr(status)+', no archive written');
      DeleteFile(FTmpArchive);
    end;
  finally
    // staging dir only holds symlinks/copies we made; deleting it never
    // touches the real settings/DB files
    if FStageDir<>'' then
      DeleteDirectory(FStageDir,False);
    BackupInProgress:=False;
  end;
end;

procedure WriteBackupToFile(const AFileName:String);
var
  params:TStringList;
  workdir,stagedir,tmparchive:String;
  sources:array[0..7] of String;
  i,staged:Integer;
  relname:String;
begin
  if BackupInProgress then
    Exit;
  if not ZipExeAvailable then
  begin
    Logger.SendError('Backup skipped: 7z executable not found ('+
      CURRENT_ZIP_EXE+')');
    Exit;
  end;
  if not DirectoryExists(BACKUP_FOLDER) then
    ForceDirectories(BACKUP_FOLDER);

  sources[0]:=SETTINGS_FILE;
  sources[1]:=ACCOUNTS_FILE;
  sources[2]:=MODULES_FILE;
  sources[3]:=LUA_REPO_FILE;
  sources[4]:=LUA_REPO_WORK_FILE;
  sources[5]:=DOWNLOADSDB_FILE;
  sources[6]:=DOWNLOADEDCHAPTERSDB_FILE;
  sources[7]:=FAVORITESDB_FILE;

  // write to a temp name in the same folder (same filesystem, so the
  // rename on success is atomic); the leading dot keeps it out of
  // DoBackupToday's fmdbackup_*.7z pruning scan
  tmparchive:=BACKUP_FOLDER+'.fmdbackup-tmp-'+IntToStr(GetProcessID)+'.'+
    BACKUP_FILE_EXT;
  DeleteFile(tmparchive);

  params:=TStringList.Create;
  stagedir:='';
  try
    params.Add('a');
    params.Add(tmparchive);
    params.Add('-stl');
    params.Add('-ssw');
    {$IFNDEF WINDOWS}
    // nobody reads our pipes - silence 7z instead of letting it spam
    // the launching terminal with banners and missing-file warnings;
    // flags supported since 7-Zip 16 / p7zip 16
    params.Add('-bso0');
    params.Add('-bsp0');
    params.Add('-bse0');
    {$ENDIF}

    {$IFDEF UNIX}
    // On Linux the files live in absolute XDG paths (settings in the
    // config dir, DBs in the data dir); passing them to 7z directly
    // would store entries like home/<user>/.config/fmd2/settings.json,
    // which breaks restore/migration and leaks the username. Stage
    // symlinks in a temp dir reproducing the Windows layout
    // (userdata/<name> for every file, settings.json included) and
    // archive the relative names. 7z follows symlinks unless -l is
    // given, so the archive holds file contents, not links.
    stagedir:=GetTempDir(False)+'fmd2-backup-'+IntToStr(GetProcessID)+
      PathDelim;
    DeleteDirectory(stagedir,False);
    ForceDirectories(stagedir+'userdata');
    workdir:=stagedir;
    staged:=0;
    for i:=Low(sources) to High(sources) do
    begin
      if not FileExists(sources[i]) then
        Continue;
      relname:='userdata'+PathDelim+ExtractFileName(sources[i]);
      if (fpSymlink(PChar(sources[i]),PChar(stagedir+relname))<>0) and
         not CopyFile(sources[i],stagedir+relname) then
      begin
        Logger.SendError('Backup: could not stage '+sources[i]);
        Continue;
      end;
      params.Add(relname);
      Inc(staged);
    end;
    if staged=0 then
    begin
      Logger.SendError('Backup skipped: no settings/DB files found to archive');
      DeleteDirectory(stagedir,False);
      Exit;
    end;
    {$ELSE}
    workdir:=FMD_DIRECTORY;
    for i:=Low(sources) to High(sources) do
      params.Add(CleanPath(sources[i]));
    {$ENDIF}

    BackupInProgress:=True;
    try
      TBackupThread.Create(CURRENT_ZIP_EXE,workdir,tmparchive,AFileName,
        stagedir,params).Start;
      params:=nil; // thread owns it now
    except
      on E:Exception do
      begin
        BackupInProgress:=False;
        Logger.SendError('Backup failed to start: '+E.Message);
        if stagedir<>'' then
          DeleteDirectory(stagedir,False);
        raise;
      end;
    end;
  finally
    params.Free;
  end;
end;

end.
