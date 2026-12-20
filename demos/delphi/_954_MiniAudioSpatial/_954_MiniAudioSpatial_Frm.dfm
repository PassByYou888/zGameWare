object _954_MiniAudioSpatial_Form: T_954_MiniAudioSpatial_Form
  Left = 0
  Top = 0
  Caption = 'Lesson 4 - miniaudio spatial'
  ClientHeight = 780
  ClientWidth = 1100
  Color = 16448251
  Font.Charset = DEFAULT_CHARSET
  Font.Color = 2105376
  Font.Height = -16
  Font.Name = 'Segoe UI'
  Font.Style = []
  Position = poScreenCenter
  OnClose = FormClose
  OnCreate = FormCreate
  OnDestroy = FormDestroy
  TextHeight = 21
  Constraints.MinHeight = 720
  Constraints.MinWidth = 980
  object HeaderPanel: TPanel
    Left = 0
    Top = 0
    Width = 1100
    Height = 124
    Align = alTop
    BevelOuter = bvNone
    Color = clWhite
    ParentBackground = False
    TabOrder = 0
    object TitleLabel: TLabel
      Left = 24
      Top = 10
      Width = 420
      Height = 31
      Caption = 'Position matters'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 2105376
      Font.Height = -24
      Font.Name = 'Segoe UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object SubTitleLabel: TLabel
      Left = 26
      Top = 44
      Width = 720
      Height = 21
      Caption = 
        'ma_spatializer: side -> panning, movement -> Doppler, radius -> att' +
        'enuation'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 8421504
      Font.Height = -16
      Font.Name = 'Segoe UI'
      Font.Style = []
      ParentFont = False
    end
    object UsageLabel: TLabel
      Left = 26
      Top = 64
      Width = 940
      Height = 52
      Anchors = [akLeft, akTop, akRight]
      AutoSize = False
      Caption = 
        'What it is for: one looping source orbits a listener; the pad shows' +
        ' where it is, the numbers show what the spatializer did.'#13#10'Click pat' +
        'h: Play -> drag Radius (gain goes down) and Speed (pitch bends) -> u' +
        'ntick Orbit -> tick Mute listener.'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 2105376
      Font.Height = -16
      Font.Name = 'Segoe UI'
      Font.Style = []
      ParentFont = False
      WordWrap = True
    end
    object InfoLabel: TLabel
      Left = 760
      Top = 12
      Width = 316
      Height = 21
      Anchors = [akTop, akRight]
      Alignment = taRightJustify
      Caption = 'one source, one listener'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 12480256
      Font.Height = -16
      Font.Name = 'Segoe UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
  end
  object InfoBar: TStatusBar
    Left = 0
    Top = 754
    Width = 1100
    Height = 26
    Panels = <>
    SimplePanel = True
    SimpleText = 'press Play to start the orbit'
  end
  object SidePanel: TPanel
    Left = 0
    Top = 124
    Width = 360
    Height = 630
    Align = alLeft
    BevelOuter = bvNone
    Color = 16053750
    ParentBackground = False
    TabOrder = 1
    object EarGroup: TGroupBox
      Left = 14
      Top = 12
      Width = 332
      Height = 104
      Caption = ' Listener ear '
      TabOrder = 0
      object DopplerLabel: TLabel
        Left = 14
        Top = 24
        Width = 300
        Height = 21
        Caption = 'Doppler factor  1.0'
      end
      object DopplerTrack: TTrackBar
        Left = 10
        Top = 44
        Width = 312
        Height = 30
        Anchors = [akLeft, akTop, akRight]
        Max = 20
        Position = 10
        TabOrder = 0
        TickStyle = tsNone
        OnChange = ParamsChange
      end
    end
    object SrcGroup: TGroupBox
      Left = 14
      Top = 124
      Width = 332
      Height = 190
      Caption = ' Source '
      TabOrder = 1
      object RolloffLabel: TLabel
        Left = 14
        Top = 22
        Width = 300
        Height = 21
        Caption = 'Rolloff  1.0'
      end
      object MinDistLabel: TLabel
        Left = 14
        Top = 74
        Width = 300
        Height = 21
        Caption = 'Min distance  1.0 m'
      end
      object MaxDistLabel: TLabel
        Left = 14
        Top = 126
        Width = 300
        Height = 21
        Caption = 'Max distance  40 m'
      end
      object RolloffTrack: TTrackBar
        Left = 10
        Top = 42
        Width = 312
        Height = 28
        Anchors = [akLeft, akTop, akRight]
        Max = 40
        Min = 1
        Position = 10
        TabOrder = 0
        TickStyle = tsNone
        OnChange = ParamsChange
      end
      object MinDistTrack: TTrackBar
        Left = 10
        Top = 94
        Width = 312
        Height = 28
        Anchors = [akLeft, akTop, akRight]
        Max = 50
        Min = 1
        Position = 10
        TabOrder = 1
        TickStyle = tsNone
        OnChange = ParamsChange
      end
      object MaxDistTrack: TTrackBar
        Left = 10
        Top = 146
        Width = 312
        Height = 28
        Anchors = [akLeft, akTop, akRight]
        Max = 200
        Min = 5
        Position = 40
        TabOrder = 2
        TickStyle = tsNone
        OnChange = ParamsChange
      end
    end
    object MotionGroup: TGroupBox
      Left = 14
      Top = 322
      Width = 332
      Height = 150
      Caption = ' Motion '
      TabOrder = 2
      object RadiusLabel: TLabel
        Left = 14
        Top = 22
        Width = 300
        Height = 21
        Caption = 'Orbit radius  3.0 m'
      end
      object SpeedLabel: TLabel
        Left = 14
        Top = 88
        Width = 300
        Height = 21
        Caption = 'Speed  1.0 m/s'
      end
      object RadiusTrack: TTrackBar
        Left = 10
        Top = 42
        Width = 312
        Height = 28
        Anchors = [akLeft, akTop, akRight]
        Max = 100
        Min = 1
        Position = 30
        TabOrder = 0
        TickStyle = tsNone
        OnChange = ParamsChange
      end
      object SpeedTrack: TTrackBar
        Left = 10
        Top = 108
        Width = 312
        Height = 28
        Anchors = [akLeft, akTop, akRight]
        Max = 40
        Position = 10
        TabOrder = 1
        TickStyle = tsNone
        OnChange = ParamsChange
      end
    end
    object OrbitCheck: TCheckBox
      Left = 14
      Top = 482
      Width = 332
      Height = 24
      Caption = 'Orbit (untick to park the source)'
      Checked = True
      State = cbChecked
      TabOrder = 3
      OnClick = OrbitCheckClick
    end
    object MuteCheck: TCheckBox
      Left = 14
      Top = 510
      Width = 332
      Height = 24
      Caption = 'Mute listener (stop evaluating position)'
      TabOrder = 4
      OnClick = MuteCheckClick
    end
    object PlayButton: TButton
      Left = 14
      Top = 552
      Width = 150
      Height = 40
      Anchors = [akLeft, akBottom]
      Caption = 'Play'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 2105376
      Font.Height = -16
      Font.Name = 'Segoe UI'
      Font.Style = [fsBold]
      ParentFont = False
      TabOrder = 5
      OnClick = PlayButtonClick
    end
    object StopButton: TButton
      Left = 176
      Top = 552
      Width = 150
      Height = 40
      Anchors = [akLeft, akBottom]
      Caption = 'Stop'
      Enabled = False
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 2105376
      Font.Height = -16
      Font.Name = 'Segoe UI'
      Font.Style = [fsBold]
      ParentFont = False
      TabOrder = 6
      OnClick = StopButtonClick
    end
  end
  object StagePanel: TPanel
    Left = 360
    Top = 124
    Width = 740
    Height = 630
    Align = alClient
    BevelOuter = bvNone
    Color = 16448251
    ParentBackground = False
    TabOrder = 2
    object BottomPanel: TPanel
      Left = 0
      Top = 522
      Width = 740
      Height = 108
      Align = alBottom
      BevelOuter = bvNone
      Color = 16448251
      ParentBackground = False
      TabOrder = 0
      object PadHint: TLabel
        Left = 20
        Top = 8
        Width = 700
        Height = 21
        Anchors = [akLeft, akTop, akRight]
        Caption = 'front is up, right is right - the listener sits at the centre'
        Font.Charset = DEFAULT_CHARSET
        Font.Color = 8421504
        Font.Height = -16
        Font.Name = 'Segoe UI'
        Font.Style = []
        ParentFont = False
      end
      object ListenerInfo: TLabel
        Left = 20
        Top = 34
        Width = 700
        Height = 21
        Anchors = [akLeft, akTop, akRight]
        Caption = 'distance 0.00 m   gain 1.000   pitch 1.0000'
        Font.Charset = DEFAULT_CHARSET
        Font.Color = 2105376
        Font.Height = -16
        Font.Name = 'Segoe UI'
        Font.Style = [fsBold]
        ParentFont = False
      end
    end
    object PadBox: TPaintBox
      Left = 20
      Top = 20
      Width = 696
      Height = 494
      Align = alClient
      AlignWithMargins = True
      Margins.Left = 20
      Margins.Top = 20
      Margins.Right = 24
      Margins.Bottom = 8
      OnPaint = PadBoxPaint
    end
  end
  object UITimer: TTimer
    Enabled = False
    Interval = 40
    OnTimer = UITimerTimer
    Left = 1040
    Top = 24
  end
end
