object _952_MiniAudioPlayer_Form: T_952_MiniAudioPlayer_Form
  Left = 0
  Top = 0
  Caption = 'Lesson 2 - miniaudio player'
  ClientHeight = 730
  ClientWidth = 1040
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
  Constraints.MinHeight = 660
  Constraints.MinWidth = 920
  object HeaderPanel: TPanel
    Left = 0
    Top = 0
    Width = 1040
    Height = 124
    Align = alTop
    BevelOuter = bvNone
    Color = clWhite
    ParentBackground = False
    TabOrder = 0
    object TitleLabel: TLabel
      Left = 24
      Top = 10
      Width = 400
      Height = 31
      Caption = 'Play a file'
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
      Width = 700
      Height = 21
      Caption = 
        'ma_decoder reads the file  ->  ma_device calls back  ->  the callb' +
        'ack pulls frames'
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
      Width = 900
      Height = 52
      Anchors = [akLeft, akTop, akRight]
      AutoSize = False
      Caption = 
        'What it is for: play a real file through a decoder you drive yours' +
        'elf, and seek anywhere while it plays.'#13#10'Click path: Play -> drag ' +
        'the round dot on the strip -> tick Loop -> drop an MP3 on the window.'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 2105376
      Font.Height = -16
      Font.Name = 'Segoe UI'
      Font.Style = []
      ParentFont = False
      WordWrap = True
    end
    object InfoLabel: TLabel
      Left = 700
      Top = 12
      Width = 316
      Height = 21
      Anchors = [akTop, akRight]
      Alignment = taRightJustify
      Caption = 'no file yet'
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
    Top = 704
    Width = 1040
    Height = 26
    Panels = <>
    SimplePanel = True
    SimpleText = 'open a file to begin'
  end
  object SidePanel: TPanel
    Left = 0
    Top = 124
    Width = 360
    Height = 580
    Align = alLeft
    BevelOuter = bvNone
    Color = 16053750
    ParentBackground = False
    TabOrder = 1
    object FileGroup: TGroupBox
      Left = 16
      Top = 14
      Width = 328
      Height = 150
      Caption = ' File '
      TabOrder = 0
      object OpenButton: TButton
        Left = 12
        Top = 24
        Width = 304
        Height = 36
        Caption = 'Open file...   (or drop one here)'
        TabOrder = 0
        OnClick = OpenButtonClick
      end
      object NameLabel: TLabel
        Left = 14
        Top = 66
        Width = 300
        Height = 46
        AutoSize = False
        Caption = 'no file loaded'
        Font.Charset = DEFAULT_CHARSET
        Font.Color = 2105376
        Font.Height = -16
        Font.Name = 'Segoe UI'
        Font.Style = []
        ParentFont = False
        WordWrap = True
      end
      object FormatLabel: TLabel
        Left = 14
        Top = 116
        Width = 300
        Height = 20
        Caption = ''
        Font.Charset = DEFAULT_CHARSET
        Font.Color = 8421504
        Font.Height = -16
        Font.Name = 'Segoe UI'
        Font.Style = []
        ParentFont = False
      end
    end
    object TransportGroup: TGroupBox
      Left = 16
      Top = 176
      Width = 328
      Height = 128
      Caption = ' Transport '
      TabOrder = 1
      object PlayButton: TButton
        Left = 12
        Top = 28
        Width = 148
        Height = 40
        Caption = 'Play'
        Font.Charset = DEFAULT_CHARSET
        Font.Color = 2105376
        Font.Height = -16
        Font.Name = 'Segoe UI'
        Font.Style = [fsBold]
        ParentFont = False
        TabOrder = 0
        OnClick = PlayButtonClick
      end
      object StopButton: TButton
        Left = 168
        Top = 28
        Width = 148
        Height = 40
        Caption = 'Stop'
        Font.Charset = DEFAULT_CHARSET
        Font.Color = 2105376
        Font.Height = -16
        Font.Name = 'Segoe UI'
        Font.Style = []
        ParentFont = False
        TabOrder = 1
        OnClick = StopButtonClick
      end
      object LoopCheck: TCheckBox
        Left = 14
        Top = 84
        Width = 300
        Height = 22
        Caption = 'Loop'
        TabOrder = 2
        OnClick = LoopCheckClick
      end
    end
    object VolumeGroup: TGroupBox
      Left = 16
      Top = 318
      Width = 328
      Height = 106
      Caption = ' Volume '
      TabOrder = 2
      object VolLabel: TLabel
        Left = 14
        Top = 22
        Width = 300
        Height = 18
        Caption = '80 %'
      end
      object VolTrack: TTrackBar
        Left = 10
        Top = 42
        Width = 308
        Height = 32
        Anchors = [akLeft, akTop, akRight]
        Max = 100
        Position = 80
        TabOrder = 0
        TickStyle = tsNone
        OnChange = VolTrackChange
      end
    end
    object HintLabel: TLabel
      Left = 18
      Top = 436
      Width = 322
      Height = 130
      Anchors = [akLeft, akTop, akBottom]
      AutoSize = False
      Caption = 
        'WAV, FLAC and MP3 all go through the same decoder.'#13#10#13#10'The seek b' +
        'ar works because the decoder implements seek; a plain engine sound' +
        ' does not.'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 8421504
      Font.Height = -16
      Font.Name = 'Segoe UI'
      Font.Style = []
      ParentFont = False
      WordWrap = True
    end
  end
  object StagePanel: TPanel
    Left = 360
    Top = 124
    Width = 680
    Height = 580
    Align = alClient
    BevelOuter = bvNone
    Color = 16448251
    ParentBackground = False
    TabOrder = 2
    object TimeLabel: TLabel
      Left = 0
      Top = 550
      Width = 680
      Height = 30
      Align = alBottom
      Alignment = taCenter
      Caption = '0:00 / 0:00'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 8421504
      Font.Height = -16
      Font.Name = 'Segoe UI'
      Font.Style = []
      ParentFont = False
      Layout = tlCenter
    end
    object ScopeBox: TPaintBox
      Left = 20
      Top = 20
      Width = 636
      Height = 522
      Align = alClient
      AlignWithMargins = True
      Margins.Left = 20
      Margins.Top = 20
      Margins.Right = 24
      Margins.Bottom = 8
      OnMouseDown = ScopeBoxMouseDown
      OnMouseMove = ScopeBoxMouseMove
      OnMouseUp = ScopeBoxMouseUp
      OnPaint = ScopeBoxPaint
    end
  end
  object UITimer: TTimer
    Interval = 50
    OnTimer = UITimerTimer
    Left = 976
    Top = 24
  end
end
