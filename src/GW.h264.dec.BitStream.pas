{ H.264 decoder bit reader and NAL splitter.
  Attached buffers are borrowed, not owned. TH264NALSplitter copies each NAL
  payload into an internal buffer, removing emulation-prevention bytes before
  TH264RBSPBitReader parses syntax. Read errors latch in the error flag; callers
  must check it instead of assuming more bits are available. }
unit GW.h264.dec.BitStream;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  Z.Core, GW.h264.Types;

type
  TH264RBSPBitReader = record
    buf: uint8_p;
    total_bits: Int32;
    bit_pos: Int32;
    error: Boolean;
    procedure Attach(const p: uint8_p; const len: Int32);
    procedure Reset;
    function ReadBit: Int32;
    function ReadBits(const n: Int32): Int32;
    function PeekBits(const n: Int32): Int32;
    procedure SkipBits(const n: Int32);
    function ReadUE: Int32;
    function ReadSE: Int32;
    function ReadTE(const range_: Int32): Int32;
    procedure ByteAlign;
    function ByteAligned: Boolean;
    function BitsLeft: Int32;
    function AtEnd: Boolean;
  end;

  TH264NALUnit = record
    ref_idc: Int32;
    unit_type: Int32;
    data: uint8_p;
    size: Int32;
    valid: Boolean;
  end;

  TH264NALSplitter = class(TCore_Object_Intermediate)
  private
    FData: uint8_p;
    FSize: Int32;
    FPos: Int32;
    FBuf: uint8_p;
    FBufSize: Int32;
    FCur: TH264NALUnit;
    procedure EnsureBuf(const n: Int32);
  public
    constructor Create;
    destructor Destroy; override;
    procedure Attach(const p: uint8_p; const len: Int32);
    function Next: Boolean;
    property Current: TH264NALUnit read FCur;
  end;

implementation

procedure TH264RBSPBitReader.Attach(const p: uint8_p; const len: Int32);
begin
  buf := p;
  total_bits := len * 8;
  bit_pos := 0;
  error := False;
end;

procedure TH264RBSPBitReader.Reset;
begin
  bit_pos := 0;
  error := False;
end;

function TH264RBSPBitReader.ReadBit: Int32;
begin
  if bit_pos >= total_bits then
    begin
      error := True;
      Result := 0;
      Exit;
    end;
  Result := (buf[bit_pos shr 3] shr (7 - (bit_pos and 7))) and 1;
  inc(bit_pos);
end;

function TH264RBSPBitReader.ReadBits(const n: Int32): Int32;
var
  i: Int32;
  v: Int32;
begin
  if n <= 0 then
      Exit(0);
  if (n > 32) or (bit_pos + n > total_bits) then
    begin
      error := True;
      Result := 0;
      Exit;
    end;
  v := 0;
  for i := 0 to n - 1 do
      v := (v shl 1) or ((buf[(bit_pos + i) shr 3] shr (7 - ((bit_pos + i) and 7))) and 1);
  inc(bit_pos, n);
  Result := v;
end;

function TH264RBSPBitReader.PeekBits(const n: Int32): Int32;
var
  i: Int32;
  v: Int32;
begin
  if n <= 0 then
      Exit(0);
  if (n > 32) or (bit_pos + n > total_bits) then
    begin
      error := True;
      Result := 0;
      Exit;
    end;
  v := 0;
  for i := 0 to n - 1 do
      v := (v shl 1) or ((buf[(bit_pos + i) shr 3] shr (7 - ((bit_pos + i) and 7))) and 1);
  Result := v;
end;

procedure TH264RBSPBitReader.SkipBits(const n: Int32);
begin
  if (n < 0) or (bit_pos + n > total_bits) then
    begin
      error := True;
      bit_pos := total_bits;
      Exit;
    end;
  inc(bit_pos, n);
end;

function TH264RBSPBitReader.ReadUE: Int32;
var
  zeros, v: Int32;
begin
  zeros := 0;
  while ReadBit = 0 do
    begin
      inc(zeros);
      if zeros > 31 then
        begin
          error := True;
          Exit(-1);
        end;
    end;
  if zeros = 0 then
      Result := 0
  else
    begin
      v := ReadBits(zeros);
      if error then
          Exit(-1);
      Result := (1 shl zeros) - 1 + v;
    end;
end;

function TH264RBSPBitReader.ReadSE: Int32;
var
  k: Int32;
begin
  k := ReadUE;
  if error then
      Exit(0);
  if (k and 1) = 0 then
      Result := -(k shr 1)
  else
      Result := (k + 1) shr 1;
end;

function TH264RBSPBitReader.ReadTE(const range_: Int32): Int32;
begin
  if range_ > 1 then
      Result := ReadUE
  else
      Result := 1 - ReadBit;
end;

procedure TH264RBSPBitReader.ByteAlign;
begin
  bit_pos := (bit_pos + 7) and (not 7);
  if bit_pos > total_bits then
      bit_pos := total_bits;
end;

function TH264RBSPBitReader.ByteAligned: Boolean;
begin
  Result := (bit_pos and 7) = 0;
end;

function TH264RBSPBitReader.BitsLeft: Int32;
begin
  Result := total_bits - bit_pos;
end;

function TH264RBSPBitReader.AtEnd: Boolean;
begin
  Result := bit_pos >= total_bits;
end;

constructor TH264NALSplitter.Create;
begin
  inherited Create;
  FData := nil;
  FSize := 0;
  FPos := 0;
  FBuf := nil;
  FBufSize := 0;
  FCur.ref_idc := 0;
  FCur.unit_type := 0;
  FCur.data := nil;
  FCur.size := 0;
  FCur.valid := False;
end;

destructor TH264NALSplitter.Destroy;
begin
  if FBuf <> nil then
      FreeMemory(FBuf);
  inherited Destroy;
end;

procedure TH264NALSplitter.EnsureBuf(const n: Int32);
begin
  if n <= FBufSize then
      Exit;
  if FBuf <> nil then
      FreeMemory(FBuf);
  FBufSize := n + 1024;
  FBuf := GetMemory(FBufSize);
end;

procedure TH264NALSplitter.Attach(const p: uint8_p; const len: Int32);
begin
  FData := p;
  FSize := len;
  FPos := 0;
  FCur.valid := False;
end;

function TH264NALSplitter.Next: Boolean;

  function IsStart(const i, sc_len: Int32): Boolean;
  var
    k: Int32;
  begin
    if i + sc_len > FSize then
        Exit(False);
    for k := 0 to sc_len - 2 do
      if FData[i + k] <> 0 then
          Exit(False);
    Result := FData[i + sc_len - 1] = 1;
  end;

var
  sc_pos, sc_len, i, payload_start, payload_end, next_pos, next_len: Int32;
  j, prev1, prev2, b: Int32;
  found: Boolean;
begin
  Result := False;
  FCur.valid := False;

  sc_pos := -1;
  sc_len := 0;
  i := FPos;
  while i + 2 < FSize do
    begin
      if (FData[i] = 0) and (FData[i + 1] = 0) then
        begin
          if (i + 3 < FSize) and (FData[i + 2] = 0) and (FData[i + 3] = 1) then
            begin
              sc_pos := i;
              sc_len := 4;
              Break;
            end
          else if FData[i + 2] = 1 then
            begin
              sc_pos := i;
              sc_len := 3;
              Break;
            end;
        end;
      inc(i);
    end;

  if sc_pos < 0 then
    begin
      FPos := FSize;
      Exit;
    end;

  payload_start := sc_pos + sc_len;
  next_pos := -1;
  next_len := 0;
  i := payload_start;
  while i + 2 < FSize do
    begin
      if (FData[i] = 0) and (FData[i + 1] = 0) then
        begin
          if (i + 3 < FSize) and (FData[i + 2] = 0) and (FData[i + 3] = 1) then
            begin
              next_pos := i;
              next_len := 4;
              Break;
            end
          else if FData[i + 2] = 1 then
            begin
              next_pos := i;
              next_len := 3;
              Break;
            end;
        end;
      inc(i);
    end;

  if next_pos < 0 then
    begin
      payload_end := FSize;
      FPos := FSize;
    end
  else
    begin
      payload_end := next_pos;
      FPos := next_pos;
    end;

  while (payload_end > payload_start) and (FData[payload_end - 1] = 0) do
      dec(payload_end);

  if payload_end <= payload_start then
      Exit;

  EnsureBuf(payload_end - payload_start + 8);

  j := 0;
  prev1 := 0;
  prev2 := 0;
  for i := payload_start to payload_end - 1 do
    begin
      b := FData[i];
      if (b = 3) and (prev1 = 0) and (prev2 = 0) then
        begin
        end
      else
        begin
          FBuf[j] := b;
          inc(j);
        end;
      prev2 := prev1;
      prev1 := b;
    end;

  if j < 1 then
      Exit;

  FCur.valid := (FBuf[0] and $80) = 0;
  FCur.ref_idc := (FBuf[0] shr 5) and 3;
  FCur.unit_type := FBuf[0] and $1F;
  FCur.data := FBuf + 1;
  FCur.size := j - 1;
  Result := True;
end;

end.
