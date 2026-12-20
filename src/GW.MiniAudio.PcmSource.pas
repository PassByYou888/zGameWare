{ ****************************************************************************** }
{ * Z.MiniAudio.PcmSource                                                   * }
{ * ------------------------------------------------------------------------ * }
{ * Minimal contract every container reader honours so TmaDecoder can drive   * }
{ * WAV and FLAC through one code path.                                       * }
{ *                                                                          * }
{ * Readers expose their frames in a native PCM format (never compressed) and * }
{ * may be slower on random access than on streaming; the decoder only seeks  * }
{ * when the caller asks for it.                                              * }
{ ****************************************************************************** }

unit GW.MiniAudio.PcmSource;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  SysUtils,
  GW.MiniAudio.Types;

type
  { Base class for decodable containers. All frame counts are in PCM frames
    (one frame = one sample per channel). }
  TmaPcmSource = class
  public
    { Reads up to aFrameCount frames. Returns MA_AT_END when nothing was left,
      MA_SUCCESS otherwise; aFramesRead may be smaller than requested. }
    function ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
      out aFramesRead: ma_uint64): ma_result; virtual; abstract;
    function SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result; virtual; abstract;

    function NativeFormat: ma_format; virtual; abstract;
    function NativeChannels: ma_uint32; virtual; abstract;
    function NativeSampleRate: ma_uint32; virtual; abstract;
    function LengthInPcmFrames: ma_uint64; virtual; abstract;
    function CursorInPcmFrames: ma_uint64; virtual; abstract;
  end;

implementation

end.
