{ ****************************************************************************** }
{ * Z.DrawEngine.Chart.All                                                   * }
{ * Convenience aggregator for the built-in chart types.                      * }
{ *                                                                           * }
{ * Series types register themselves in their unit initialisation sections.    * }
{ * A program that only lists Z.DrawEngine.Chart will get a registry without   * }
{ * any built-in type and AddSeries('bar', ...) will fail at run time. Adding  * }
{ * this unit to the uses clause pulls in every built-in type, so a small      * }
{ * program can simply write:                                                  * }
{ *                                                                           * }
{ *   uses Z.DrawEngine.Chart, Z.DrawEngine.Chart.All;                         * }
{ *                                                                           * }
{ * Lean builds may instead list only the type units they actually use, e.g.   * }
{ * Z.DrawEngine.Chart.Line and Z.DrawEngine.Chart.Bar; the linker then drops  * }
{ * the unused renderers.                                                      * }
{ ****************************************************************************** }
unit GW.DrawEngine.Chart.All;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

{ No declarations: the value of this unit is its dependency list. The compiler
  emits the initialisation sections of all listed units because they are used
  here, and those sections call RegisterChartSeries. }
uses
  GW.DrawEngine.Chart.Reference,
  GW.DrawEngine.Chart.Line,
  GW.DrawEngine.Chart.Area,
  GW.DrawEngine.Chart.Bar,
  GW.DrawEngine.Chart.Scatter,
  GW.DrawEngine.Chart.Pie,
  GW.DrawEngine.Chart.Histogram,
  GW.DrawEngine.Chart.Candle,
  GW.DrawEngine.Chart.ErrorBar,
  GW.DrawEngine.Chart.Roc,
  GW.DrawEngine.Chart.Box,
  GW.DrawEngine.Chart.Heatmap,
  GW.DrawEngine.Chart.Depth3D,
  GW.DrawEngine.Chart.Solid3D,
  GW.DrawEngine.Chart.Project3D,
  GW.DrawEngine.Chart.Disc3D,
  GW.DrawEngine.Chart.ProjectDisc,
  GW.DrawEngine.Chart.Surface3D,
  GW.DrawEngine.Chart.Composite,
  GW.DrawEngine.Chart.Hierarchy;

implementation

end.
