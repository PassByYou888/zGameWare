{ ****************************************************************************** }
{ * Z.MiniAudio.Vfs                                                         * }
{ * ------------------------------------------------------------------------ * }
{ * The file abstraction miniaudio routes every decoder, encoder and the      * }
{ * resource manager through (ma_vfs, ma_default_vfs).                        * }
{ *                                                                          * }
{ * Upstream keeps a table of function pointers so an application can plug    * }
{ * its own storage in (memory, archive, network). The Pascal port keeps the  * }
{ * same shape with a class: TmaVfs declares the contract, TmaDefaultVfs      * }
{ * implements it on TFileStream, and ma_vfs returns the process wide         * }
{ * instance the rest of the library uses.                                    * }
{ *                                                                          * }
{ * ma_vfs_open_and_read_file() (read a whole file into memory) is provided   * }
{ * too, because that is what decoders need when they cannot stream.          * }
{ ****************************************************************************** }

unit GW.MiniAudio.Vfs;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils;

type
  { How a file is opened. Mirrors ma_open_mode_flags. }
  ma_open_mode = Integer;

const
  ma_open_mode_read       = 0;
  ma_open_mode_write      = 1;
  ma_open_mode_read_write = 2;

type
  { One open file. Backends may derive from this to carry their own state. }
  TmaVfsFile = class
  public
    Path: string;
    Stream: TFileStream;
    constructor Create (const aPath: string; aStream: TFileStream);
    destructor Destroy; override;
  end;

  { The storage contract. Only the default implementation ships with the port,
    but decoders take a TmaVfs so an application can substitute its own. }
  TmaVfs = class
  public
    { Returns nil and sets aResult on failure. }
    function Open (const aPath: string; aMode: ma_open_mode; out aResult: ma_result): TmaVfsFile; virtual; abstract;
    procedure Close (aFile: TmaVfsFile); virtual;
    function Read (aFile: TmaVfsFile; aBuffer: Pointer; aBytesToRead: NativeUInt;
      out aBytesRead: NativeUInt): ma_result; virtual;
    function Write (aFile: TmaVfsFile; aBuffer: Pointer; aBytesToWrite: NativeUInt;
      out aBytesWritten: NativeUInt): ma_result; virtual;
    function Seek (aFile: TmaVfsFile; aOffset: ma_int64; aOrigin: ma_seek_origin;
      out aNewOffset: ma_int64): ma_result; virtual;
    function Tell (aFile: TmaVfsFile; out aOffset: ma_int64): ma_result; virtual;
    function Info (aFile: TmaVfsFile; out aSizeInBytes: ma_uint64): ma_result; virtual;
  end;

  { TFileStream backed files with the same semantics as ma_default_vfs. }
  TmaDefaultVfs = class (TmaVfs)
  public
    function Open (const aPath: string; aMode: ma_open_mode; out aResult: ma_result): TmaVfsFile; override;
  end;

{ Process wide VFS used by the rest of the library. }
function ma_vfs: TmaVfs;

{ Reads a whole file into a buffer allocated with ma_malloc. The caller frees
  it with ma_free(aData, aCallbacks). }
function ma_vfs_open_and_read_file (const aPath: string; out aData: PByte;
  out aSizeInBytes: NativeUInt; const aCallbacks: ma_allocation_callbacks): ma_result;

implementation

var
  GDefaultVfs: TmaVfs = nil;

function ma_vfs: TmaVfs;
begin
  if GDefaultVfs = nil then
    GDefaultVfs := TmaDefaultVfs.Create;
  Result := GDefaultVfs;
end;

constructor TmaVfsFile.Create (const aPath: string; aStream: TFileStream);
begin
  inherited Create;
  Path := aPath;
  Stream := aStream;
end;

destructor TmaVfsFile.Destroy;
begin
  Stream.Free;
  inherited;
end;

procedure TmaVfs.Close (aFile: TmaVfsFile);
begin
  aFile.Free;
end;

function TmaVfs.Read (aFile: TmaVfsFile; aBuffer: Pointer; aBytesToRead: NativeUInt;
  out aBytesRead: NativeUInt): ma_result;
var
  n: Integer;
begin
  aBytesRead := 0;
  if (aFile = nil) or (aBuffer = nil) then
    Exit(MA_INVALID_ARGS);
  if aBytesToRead = 0 then
    Exit(MA_SUCCESS);
  if aBytesToRead > NativeUInt(High(Integer)) then
    Exit(MA_INVALID_ARGS);
  n := aFile.Stream.Read(aBuffer^, Integer(aBytesToRead));
  aBytesRead := NativeUInt(n);
  if n < 0 then
    Result := MA_ERROR
  else
    Result := MA_SUCCESS;
end;

function TmaVfs.Write (aFile: TmaVfsFile; aBuffer: Pointer; aBytesToWrite: NativeUInt;
  out aBytesWritten: NativeUInt): ma_result;
var
  n: Integer;
begin
  aBytesWritten := 0;
  if (aFile = nil) or (aBuffer = nil) then
    Exit(MA_INVALID_ARGS);
  if aBytesToWrite = 0 then
    Exit(MA_SUCCESS);
  if aBytesToWrite > NativeUInt(High(Integer)) then
    Exit(MA_INVALID_ARGS);
  n := aFile.Stream.Write(aBuffer^, Integer(aBytesToWrite));
  aBytesWritten := NativeUInt(n);
  if n < 0 then
    Result := MA_ERROR
  else
    Result := MA_SUCCESS;
end;

function TmaVfs.Seek (aFile: TmaVfsFile; aOffset: ma_int64;
  aOrigin: ma_seek_origin; out aNewOffset: ma_int64): ma_result;
var
  so: TSeekOrigin;
begin
  aNewOffset := 0;
  if aFile = nil then
    Exit(MA_INVALID_ARGS);
  case aOrigin of
    ma_seek_origin_start: so := TSeekOrigin.soBeginning;
    ma_seek_origin_current: so := TSeekOrigin.soCurrent;
    ma_seek_origin_end: so := TSeekOrigin.soEnd;
  else
    Exit(MA_INVALID_ARGS);
  end;
  aNewOffset := aFile.Stream.Seek(aOffset, so);
  Result := MA_SUCCESS;
end;

function TmaVfs.Tell (aFile: TmaVfsFile; out aOffset: ma_int64): ma_result;
begin
  aOffset := 0;
  if aFile = nil then
    Exit(MA_INVALID_ARGS);
  aOffset := aFile.Stream.Position;
  Result := MA_SUCCESS;
end;

function TmaVfs.Info (aFile: TmaVfsFile; out aSizeInBytes: ma_uint64): ma_result;
begin
  aSizeInBytes := 0;
  if aFile = nil then
    Exit(MA_INVALID_ARGS);
  aSizeInBytes := ma_uint64(aFile.Stream.Size);
  Result := MA_SUCCESS;
end;

function TmaDefaultVfs.Open (const aPath: string; aMode: ma_open_mode;
  out aResult: ma_result): TmaVfsFile;
var
  fs: TFileStream;
begin
  Result := nil;
  if aPath = '' then
  begin
    aResult := MA_INVALID_ARGS;
    Exit;
  end;
  if not FileExists(aPath) and (aMode = ma_open_mode_read) then
  begin
    aResult := MA_DOES_NOT_EXIST;
    Exit;
  end;
  try
    case aMode of
      ma_open_mode_read:
        fs := TFileStream.Create(aPath, fmOpenRead or fmShareDenyWrite);
      ma_open_mode_write:
        fs := TFileStream.Create(aPath, fmCreate);
      ma_open_mode_read_write:
        if FileExists(aPath) then
          fs := TFileStream.Create(aPath, fmOpenReadWrite or fmShareDenyWrite)
        else
          fs := TFileStream.Create(aPath, fmCreate);
    else
      aResult := MA_INVALID_ARGS;
      Exit;
    end;
  except
    aResult := MA_ERROR;
    Exit;
  end;
  aResult := MA_SUCCESS;
  Result := TmaVfsFile.Create(aPath, fs);
end;

function ma_vfs_open_and_read_file (const aPath: string; out aData: PByte;
  out aSizeInBytes: NativeUInt; const aCallbacks: ma_allocation_callbacks): ma_result;
var
  f: TmaVfsFile;
  res: ma_result;
  size: ma_uint64;
  read: NativeUInt;
  buf: PByte;
begin
  aData := nil;
  aSizeInBytes := 0;

  f := ma_vfs.Open(aPath, ma_open_mode_read, res);
  if f = nil then
    Exit(res);
  try
    if ma_vfs.Info(f, size) <> MA_SUCCESS then
      Exit(MA_ERROR);
    if size = 0 then
      Exit(MA_AT_END);
    if size > NativeUInt($7FFFFFF0) then
      Exit(MA_TOO_BIG);
    buf := PByte(ma_malloc(NativeUInt(size), aCallbacks));
    if buf = nil then
      Exit(MA_OUT_OF_MEMORY);
    if ma_vfs.Read(f, buf, NativeUInt(size), read) <> MA_SUCCESS then
    begin
      ma_free(buf, aCallbacks);
      Exit(MA_ERROR);
    end;
    if read <> NativeUInt(size) then
    begin
      ma_free(buf, aCallbacks);
      Exit(MA_ERROR);
    end;
    aData := buf;
    aSizeInBytes := NativeUInt(size);
    Result := MA_SUCCESS;
  finally
    ma_vfs.Close(f);
  end;
end;

initialization

finalization
  GDefaultVfs.Free;
  GDefaultVfs := nil;

end.
