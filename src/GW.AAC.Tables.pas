{ ****************************************************************************** }
{ * Z.AAC.Tables                                                             * }
{ * ------------------------------------------------------------------------ * }
{ * Spec tables for AAC-LC: scalefactor band boundaries, Huffman codebooks,  * }
{ * TNS coefficient maps, windows, FFT/DCT twiddles and scalefactor gain     * }
{ * tables. All numeric constants live in Z.AAC.Tables.inc so the encoder,  * }
{ * decoder and every test program see identical numbers.                    * }
{ ****************************************************************************** }

unit GW.AAC.Tables;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}
{$R-}{$Q-}

interface

uses
  Z.Core, GW.AAC.Types;

{$I GW.AAC.Tables.inc}

{ Scalefactor band helpers, indexed by ADTS sampling_frequency_index. }
function AACSwbLong(aRateIndex, aBand: Integer): Integer;
function AACSwbShort(aRateIndex, aBand: Integer): Integer;
function AACNumSwbLong(aRateIndex: Integer): Integer;
function AACNumSwbShort(aRateIndex: Integer): Integer;
function AACTnsMaxBandsLong(aRateIndex: Integer): Integer;
function AACTnsMaxBandsShort(aRateIndex: Integer): Integer;

{ Decoder gain 2^((sf-100)/4) and encoder gain 2^(3*(sf-100)/16).
  sf is clamped to the frozen table range. }
function AACPow2SF(aSF: Integer): Single;
function AACPow34SF(aSF: Integer): Single;

{ Full length 2*M symmetric window lookup. i is in [0, 2*M-1].
  AAC uses the sine window and the Kaiser-Bessel derived window. }
function AACWindowLong(aKbd: Boolean; aIndex: Integer): Single;
function AACWindowShort(aKbd: Boolean; aIndex: Integer): Single;

implementation

function AACSwbLong(aRateIndex, aBand: Integer): Integer;
begin
  Result := AAC_SWB_OFFSET_1024[aRateIndex * 52 + aBand];
end;

function AACSwbShort(aRateIndex, aBand: Integer): Integer;
begin
  Result := AAC_SWB_OFFSET_128[aRateIndex * 16 + aBand];
end;

function AACNumSwbLong(aRateIndex: Integer): Integer;
begin
  Result := AAC_NUM_SWB_LONG[aRateIndex];
end;

function AACNumSwbShort(aRateIndex: Integer): Integer;
begin
  Result := AAC_NUM_SWB_SHORT[aRateIndex];
end;

function AACTnsMaxBandsLong(aRateIndex: Integer): Integer;
begin
  Result := AAC_TNS_MAX_BANDS_1024[aRateIndex];
end;

function AACTnsMaxBandsShort(aRateIndex: Integer): Integer;
begin
  Result := AAC_TNS_MAX_BANDS_128[aRateIndex];
end;

function AACPow2SF(aSF: Integer): Single;
var
  idx: Integer;
begin
  idx := aSF - AAC_SF_TABLE_MIN;
  if idx < 0 then
    idx := 0
  else if idx > AAC_SF_TABLE_MAX - AAC_SF_TABLE_MIN then
    idx := AAC_SF_TABLE_MAX - AAC_SF_TABLE_MIN;
  Result := AAC_POW2SF_TABLE[idx];
end;

function AACPow34SF(aSF: Integer): Single;
var
  idx: Integer;
begin
  idx := aSF - AAC_SF_TABLE_MIN;
  if idx < 0 then
    idx := 0
  else if idx > AAC_SF_TABLE_MAX - AAC_SF_TABLE_MIN then
    idx := AAC_SF_TABLE_MAX - AAC_SF_TABLE_MIN;
  Result := AAC_POW34SF_TABLE[idx];
end;

function AACWindowLong(aKbd: Boolean; aIndex: Integer): Single;
var
  k: Integer;
begin
  { Half window is stored; the second half mirrors the first. For a 2048
    sample window index 2047 mirrors to 0. }
  if aIndex < 1024 then
    k := aIndex
  else
    k := 2047 - aIndex;
  if aKbd then
    Result := AAC_KBD_LONG_HALF[k]
  else
    Result := AAC_SINE_LONG_HALF[k];
end;

function AACWindowShort(aKbd: Boolean; aIndex: Integer): Single;
var
  k: Integer;
begin
  if aIndex < 128 then
    k := aIndex
  else
    k := 255 - aIndex;
  if aKbd then
    Result := AAC_KBD_SHORT_HALF[k]
  else
    Result := AAC_SINE_SHORT_HALF[k];
end;

end.
