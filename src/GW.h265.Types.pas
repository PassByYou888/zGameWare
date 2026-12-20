unit GW.h265.Types;
{ H.265/HEVC base types - self-contained counterpart of Z.h264.Types }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Math, Z.Core;

const
  H265_MAX_TU_LOG2   = 5;
  H265_MIN_TU_LOG2   = 2;
  H265_MAX_CU_LOG2   = 6;
  H265_MIN_CU_LOG2   = 3;
  H265_MAX_NUM_REF   = 4;
  H265_MAX_NUM_MERGE = 5;

  // intra prediction modes
  INTRA_PLANAR       = 0;
  INTRA_DC           = 1;
  INTRA_ANGULAR_2    = 2;
  INTRA_ANGULAR_34   = 34;
  INTRA_DM_CHROMA    = 4;   // chroma DM mode, derived from the luma mode

type
  TPixel    = Byte;
  { PPixel must alias the RTL PByte, not a private ^Byte: Delphi matches
    pointer types by name, so a locally declared PByte would be incompatible
    with System.PByte in every shared Z-library call (Z.h264.Common and
    Z.MemoryRaster both take System.PByte). }
  PPixel    = PByte;
  PInt16    = ^Int16;
  PInt32    = ^Int32;
  TByteArray = array[0..MaxInt div 4 - 1] of Byte;
  PByteArray = ^TByteArray;

  TPlane = record
    Width  : Integer;
    Height : Integer;
    Stride : Integer;
    Data   : PByte;
  end;

  TPlanarImage = class
  private
    FY, FU, FV : TPlane;
    FBuffer    : PByte;
    FBufSize   : Integer;
    procedure AllocBuffer(w, h: Integer);
    function  PlaneSize: Integer;
  public
    constructor Create(w, h: Integer); overload;
    constructor Create; overload;
    destructor  Destroy; override;
    procedure   Clear(v: Byte = 0);
    procedure   DestroyPlanes;
    function    GetPixel(x, y: Integer): TPixel;
    procedure   SetPixel(x, y: Integer; v: TPixel);
    function    Clone: TPlanarImage;
    procedure   CopyFrom(src: TPlanarImage);
    property    Y: TPlane read FY;
    property    U: TPlane read FU;
    property    V: TPlane read FV;
    property    Width: Integer read FY.Width;
    property    Height: Integer read FY.Height;
    property    Buffer: PByte read FBuffer;
  end;

  TBlockInfo = record
    PredMode  : Byte;     // 0=inter, 1=intra
    Skip      : Byte;
    CbfLuma   : Byte;
    CbfChroma : Byte;
    RefIdx    : ShortInt;
    MvX, MvY  : SmallInt; // quarter-pel units
    Qp        : ShortInt;
  end;

  TBlockInfoMap = class
  private
    FW4, FH4 : Integer;
    FData    : array of TBlockInfo;
  public
    constructor Create(w4, h4: Integer);
    procedure Clear;
    function  Get(x4, y4: Integer): TBlockInfo;
    procedure Put(x4, y4: Integer; const b: TBlockInfo);
    property  W4: Integer read FW4;
    property  H4: Integer read FH4;
  end;

function Clip3(minv, maxv, v: Integer): Integer; inline;
function Clip3I(minv, maxv, v: Int64): Int64; inline;
function Clip3I64(minv, maxv, v: Int64): Int64; inline;
function Sar64(v: Int64; n: Integer): Int64; inline;
function Log2Int(v: Integer): Integer; inline;
function SignI(v: Integer): Integer; inline;
function AbsI(v: Integer): Integer; inline;

implementation

function Clip3(minv, maxv, v: Integer): Integer;
begin
  if v < minv then Result := minv
  else if v > maxv then Result := maxv
  else Result := v;
end;

function Clip3I(minv, maxv, v: Int64): Int64;
begin
  if v < minv then Result := minv
  else if v > maxv then Result := maxv
  else Result := v;
end;

function Clip3I64(minv, maxv, v: Int64): Int64;
begin
  if v < minv then Result := minv
  else if v > maxv then Result := maxv
  else Result := v;
end;

function Sar64(v: Int64; n: Integer): Int64;
begin
  if n <= 0 then Result := v
  else if v >= 0 then Result := v shr n
  else Result := -(((-v) + (Int64(1) shl n) - 1) shr n);
end;

function Log2Int(v: Integer): Integer;
begin
  Result := 0;
  while (v > 1) do
  begin
    v := v shr 1;
    Inc(Result);
  end;
end;

function SignI(v: Integer): Integer;
begin
  if v < 0 then Result := -1
  else if v > 0 then Result := 1
  else Result := 0;
end;

function AbsI(v: Integer): Integer;
begin
  if v < 0 then Result := -v else Result := v;
end;

{ TPlanarImage }

procedure TPlanarImage.AllocBuffer(w, h: Integer);
var
  cw, ch, ys, us: Integer;
begin
  DestroyPlanes;
  FY.Width := w;  FY.Height := h;
  cw := w div 2;  ch := h div 2;
  FU.Width := cw; FU.Height := ch;
  FV.Width := cw; FV.Height := ch;

  ys := ((w + 15) div 16) * 16;      // luma stride padded to a multiple of 16
  FY.Stride := ys;
  us := ((cw + 15) div 16) * 16;
  FU.Stride := us;
  FV.Stride := us;

  FBufSize := ys * h + us * ch * 2;
  GetMem(FBuffer, FBufSize);
  FillChar(FBuffer^, FBufSize, 0);
  FY.Data := FBuffer;
  FU.Data := FBuffer + ys * h;
  FV.Data := FU.Data + us * ch;
end;

function TPlanarImage.PlaneSize: Integer;
begin
  Result := FBufSize;
end;

constructor TPlanarImage.Create(w, h: Integer);
begin
  inherited Create;
  AllocBuffer(w, h);
  Clear(0);
  // chroma defaults to mid-grey 128
  if (FU.Data <> nil) then FillChar(FU.Data^, FU.Stride * FU.Height, 128);
  if (FV.Data <> nil) then FillChar(FV.Data^, FV.Stride * FV.Height, 128);
end;

constructor TPlanarImage.Create;
begin
  inherited Create;
  FBuffer := nil;
  FBufSize := 0;
  FillChar(FY, SizeOf(FY), 0);
  FillChar(FU, SizeOf(FU), 0);
  FillChar(FV, SizeOf(FV), 0);
end;

destructor TPlanarImage.Destroy;
begin
  DestroyPlanes;
  inherited Destroy;
end;

procedure TPlanarImage.DestroyPlanes;
begin
  if FBuffer <> nil then FreeMem(FBuffer);
  FBuffer := nil;
  FBufSize := 0;
  FillChar(FY, SizeOf(FY), 0);
  FillChar(FU, SizeOf(FU), 0);
  FillChar(FV, SizeOf(FV), 0);
end;

procedure TPlanarImage.Clear(v: Byte);
var
  i: Integer;
begin
  if FBuffer = nil then Exit;
  FillChar(FBuffer^, FBufSize, v);
end;

function TPlanarImage.GetPixel(x, y: Integer): TPixel;
begin
  Result := PPixel(FY.Data + y * FY.Stride)[x];
end;

procedure TPlanarImage.SetPixel(x, y: Integer; v: TPixel);
begin
  PPixel(FY.Data + y * FY.Stride)[x] := v;
end;

function TPlanarImage.Clone: TPlanarImage;
begin
  Result := TPlanarImage.Create(FY.Width, FY.Height);
  Result.CopyFrom(Self);
end;

procedure TPlanarImage.CopyFrom(src: TPlanarImage);
var
  y: Integer;
  d, s: PByte;
begin
  if (src = nil) or (src.FBuffer = nil) then Exit;
  if (FY.Width <> src.FY.Width) or (FY.Height <> src.FY.Height) then
    AllocBuffer(src.FY.Width, src.FY.Height);
  for y := 0 to FY.Height - 1 do
  begin
    d := FY.Data + y * FY.Stride;
    s := src.FY.Data + y * src.FY.Stride;
    CopyPtr(s, d, FY.Width);
  end;
  for y := 0 to FU.Height - 1 do
  begin
    d := FU.Data + y * FU.Stride;
    s := src.FU.Data + y * src.FU.Stride;
    CopyPtr(s, d, FU.Width);
  end;
  for y := 0 to FV.Height - 1 do
  begin
    d := FV.Data + y * FV.Stride;
    s := src.FV.Data + y * src.FV.Stride;
    CopyPtr(s, d, FV.Width);
  end;
end;

{ TBlockInfoMap }

constructor TBlockInfoMap.Create(w4, h4: Integer);
begin
  inherited Create;
  FW4 := w4; FH4 := h4;
  SetLength(FData, w4 * h4);
end;

procedure TBlockInfoMap.Clear;
begin
  FillChar(FData[0], Length(FData) * SizeOf(TBlockInfo), 0);
end;

function TBlockInfoMap.Get(x4, y4: Integer): TBlockInfo;
begin
  if (x4 < 0) or (y4 < 0) or (x4 >= FW4) or (y4 >= FH4) then
  begin
    FillChar(Result, SizeOf(Result), 0);
    Exit;
  end;
  Result := FData[y4 * FW4 + x4];
end;

procedure TBlockInfoMap.Put(x4, y4: Integer; const b: TBlockInfo);
begin
  if (x4 < 0) or (y4 < 0) or (x4 >= FW4) or (y4 >= FH4) then Exit;
  FData[y4 * FW4 + x4] := b;
end;

end.
