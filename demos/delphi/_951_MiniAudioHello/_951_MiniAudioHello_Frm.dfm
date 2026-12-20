object _951_MiniAudioHello_Form: T_951_MiniAudioHello_Form
  Left = 0
  Top = 0
  Caption = 'Lesson 1 - miniaudio hello world'
  ClientHeight = 690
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
  Constraints.MinHeight = 620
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
      Width = 640
      Height = 31
      Caption = 'Hello world - four calls and you have sound'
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
      Width = 660
      Height = 21
      Caption = 
        'ma_context_init  ->  ma_device_config_init  ->  ma_device_init / s' +
        'tart  ->  ma_device_stop'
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
        'What it is for: hear a tone from the shortest possible program, and' +
        ' see the exact samples the callback wrote.'#13#10'Click path: Play -> ' +
        'drag Frequency / Amplitude -> switch the waveform -> Stop.'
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
      Caption = 'press Play to open the device'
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
    Top = 664
    Width = 1040
    Height = 26
    Panels = <>
    SimplePanel = True
    SimpleText = 'ready - press Play'
  end
  object SidePanel: TPanel
    Left = 0
    Top = 124
    Width = 360
    Height = 540
    Align = alLeft
    BevelOuter = bvNone
    Color = 16053750
    ParentBackground = False
    TabOrder = 1
    object StepsLabel: TLabel
      Left = 20
      Top = 16
      Width = 320
      Height = 116
      AutoSize = False
      Caption = 
        '1  ma_context_init - pick a backend'#13#10'2  ma_device_config_init - 4' +
        '8 kHz stereo'#13#10'3  ma_device_init / start - opens it'#13#10'4  ma_device_stop' +
        ' - stop and release'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 8421504
      Font.Height = -16
      Font.Name = 'Segoe UI'
      Font.Style = []
      ParentFont = False
      WordWrap = True
    end
    object WaveGroup: TGroupBox
      Left = 16
      Top = 156
      Width = 328
      Height = 132
      Caption = ' Waveform '
      TabOrder = 0
      object WaveRadio: TRadioGroup
        Left = 12
        Top = 22
        Width = 304
        Height = 100
        Columns = 2
        ItemIndex = 0
        Items.Strings = (
          'Sine'
          'Square'
          'Triangle'
          'Sawtooth')
        TabOrder = 0
        OnClick = WaveRadioClick
      end
    end
    object ToneGroup: TGroupBox
      Left = 16
      Top = 296
      Width = 328
      Height = 156
      Caption = ' Tone '
      TabOrder = 1
      object FreqLabel: TLabel
        Left = 14
        Top = 26
        Width = 300
        Height = 21
        Caption = 'Frequency  440 Hz'
      end
      object AmpLabel: TLabel
        Left = 14
        Top = 84
        Width = 300
        Height = 21
        Caption = 'Amplitude  20 %'
      end
      object FreqTrack: TTrackBar
        Left = 10
        Top = 46
        Width = 308
        Height = 32
        Anchors = [akLeft, akTop, akRight]
        Max = 2000
        Min = 60
        Position = 440
        TabOrder = 0
        TickStyle = tsNone
        OnChange = FreqTrackChange
      end
      object AmpTrack: TTrackBar
        Left = 10
        Top = 104
        Width = 308
        Height = 32
        Anchors = [akLeft, akTop, akRight]
        Max = 80
        Position = 20
        TabOrder = 1
        TickStyle = tsNone
        OnChange = AmpTrackChange
      end
    end
    object PlayButton: TButton
      Left = 16
      Top = 468
      Width = 156
      Height = 40
      Anchors = [akLeft, akBottom]
      Caption = 'Play'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 2105376
      Font.Height = -16
      Font.Name = 'Segoe UI'
      Font.Style = [fsBold]
      ParentFont = False
      TabOrder = 2
      OnClick = PlayButtonClick
    end
    object StopButton: TButton
      Left = 188
      Top = 468
      Width = 156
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
      TabOrder = 3
      OnClick = StopButtonClick
    end
  end
  object StagePanel: TPanel
    Left = 360
    Top = 124
    Width = 680
    Height = 540
    Align = alClient
    BevelOuter = bvNone
    Color = 16448251
    ParentBackground = False
    TabOrder = 2
    object ScopeCaption: TLabel
      Left = 0
      Top = 512
      Width = 680
      Height = 28
      Align = alBottom
      Alignment = taCenter
      Caption = 'live output - the samples the audio callback wrote'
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
      Height = 484
      Align = alClient
      AlignWithMargins = True
      Margins.Left = 20
      Margins.Top = 20
      Margins.Right = 24
      Margins.Bottom = 8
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
