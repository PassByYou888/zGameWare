{ Fixed-width integer and pointer aliases for the H.264 units.
  Uses Pascal built-ins with explicit signedness and width so bitstream and
  pixel code does not depend on platform Integer sizes. No ownership semantics. }
unit GW.h264.Types;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses Z.Core;

type
  int8_t = ShortInt;
  int16_t = SmallInt;
  int32_t = Integer;
  Int64_t = Int64;

  uint8_t = Byte;
  uint16_t = Word;
  uint32_t = Cardinal;
  uint64_t = UInt64;

  int8_p = PShortInt;
  int16_p = PSmallInt;
  int32_p = PInteger;
  int64_p = PInt64;

  uint8_p = PByte;
  uint16_p = PWORD;
  uint32_p = PCardinal;
  uint64_p = PUInt64;

implementation

end.
