{ ****************************************************************************** }
{ * Z.MiniAudio                                                             * }
{ * ------------------------------------------------------------------------ * }
{ * Build/verification unit for the whole library.                           * }
{ *                                                                          * }
{ * Delphi does not re-export identifiers across units, so applications must  * }
{ * list the concrete units they use (Z.MiniAudio.Device, ...Wav, ...). This  * }
{ * unit exists so a single compile of it proves that every unit of the port  * }
{ * still builds together on a given target.                                  * }
{ *                                                                          * }
{ * Pascal port of miniaudio 0.11.26 (https://github.com/mackron/miniaudio).  * }
{ * The public API keeps miniaudio's naming so the C documentation stays      * }
{ * applicable; Pascal friendly aliases are provided where they help.         * }
{ ****************************************************************************** }

unit GW.MiniAudio;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils,
  GW.MiniAudio.Convert,
  GW.MiniAudio.RingBuffer,
  GW.MiniAudio.DataSource,
  GW.MiniAudio.PcmSource,
  GW.MiniAudio.Wav,
  GW.MiniAudio.Flac,
  GW.MiniAudio.Mp3,
  GW.MiniAudio.AAC,
  GW.MiniAudio.Opus,
  GW.MiniAudio.Decoder,
  GW.MiniAudio.Encoder,
  GW.MiniAudio.ResourceManager,
  GW.MiniAudio.Generation,
  GW.MiniAudio.ChannelConverter,
  GW.MiniAudio.Engine,
  GW.MiniAudio.Spatializer,
  GW.MiniAudio.NodeGraph,
  GW.MiniAudio.Resampler,
  GW.MiniAudio.Filters,
  GW.MiniAudio.Gain,
  GW.MiniAudio.Vfs,
  GW.MiniAudio.Jobs,
  GW.MiniAudio.PagedBuffer,
  GW.MiniAudio.Pcm,
  GW.MiniAudio.Device;

const
  { Version of the Pascal port. The upstream C version is reported separately
    so bug reports can tell the two apart. }
  MA_PASCAL_PORT_VERSION = '1.0.0';
  MA_UPSTREAM_VERSION    = '0.11.26';

implementation

end.
