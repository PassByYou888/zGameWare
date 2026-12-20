object _953_MiniAudioSynth_Form: T_953_MiniAudioSynth_Form
  Left = 0
  Top = 0
  Caption = 'Lesson 3 - miniaudio synth'
  ClientHeight = 760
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
  Constraints.MinHeight = 700
  Constraints.MinWidth = 960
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
      Width = 420
      Height = 31
      Caption = 'Synthesise it yourself'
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
        'ma_waveform / ma_pulsewave / ma_noise inside the device callback, ' +
        'plus an amplitude LFO'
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
        'What it is for: eight generators and an LFO, every sample computed' +
        ' in the audio callback - no file behind any of it.'#13#10'Click path: pic' +
        'k a Source -> drag Frequency / Amplitude / Pulse duty -> tick Tremo' +
        'lo -> click a note.'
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
      Caption = '48000 Hz  2 ch'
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
    Top = 734
    Width = 1040
    Height = 26
    Panels = <>
    SimplePanel = True
    SimpleText = 'ready'
  end
  object SidePanel: TPanel
    Left = 0
    Top = 124
    Width = 380
    Height = 610
    Align = alLeft
    BevelOuter = bvNone
    Color = 16053750
    ParentBackground = False
    TabOrder = 1
    object SourceGroup: TGroupBox
      Left = 14
      Top = 12
      Width = 352
      Height = 76
      Caption = ' Source '
      TabOrder = 0
      object SourceCombo: TComboBox
        Left = 12
        Top = 26
        Width = 328
        Height = 29
        Style = csDropDownList
        ItemIndex = 0
        TabOrder = 0
        Text = 'Sine  (ma_waveform)'
        OnChange = SourceComboChange
        Items.Strings = (
          'Sine  (ma_waveform)'
          'Square  (ma_waveform)'
          'Triangle  (ma_waveform)'
          'Sawtooth  (ma_waveform)'
          'Pulse  (ma_pulsewave, duty)'
          'White noise  (ma_noise)'
          'Pink noise  (ma_noise)'
          'Brown noise  (ma_noise)')
      end
    end
    object ToneGroup: TGroupBox
      Left = 14
      Top = 96
      Width = 352
      Height = 196
      Caption = ' Tone '
      TabOrder = 1
      object FreqLabel: TLabel
        Left = 14
        Top = 24
        Width = 320
        Height = 21
        Caption = 'Frequency  440 Hz'
      end
      object AmpLabel: TLabel
        Left = 14
        Top = 78
        Width = 320
        Height = 21
        Caption = 'Amplitude  20 %'
      end
      object DutyLabel: TLabel
        Left = 14
        Top = 132
        Width = 320
        Height = 21
        Caption = 'Pulse duty  50 %'
        Font.Charset = DEFAULT_CHARSET
        Font.Color = 8421504
        Font.Height = -16
        Font.Name = 'Segoe UI'
        Font.Style = []
        ParentFont = False
      end
      object FreqTrack: TTrackBar
        Left = 10
        Top = 44
        Width = 332
        Height = 30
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
        Top = 98
        Width = 332
        Height = 30
        Anchors = [akLeft, akTop, akRight]
        Max = 80
        Position = 20
        TabOrder = 1
        TickStyle = tsNone
        OnChange = AmpTrackChange
      end
      object DutyTrack: TTrackBar
        Left = 10
        Top = 152
        Width = 332
        Height = 30
        Anchors = [akLeft, akTop, akRight]
        Max = 95
        Min = 5
        Position = 50
        TabOrder = 2
        TickStyle = tsNone
        OnChange = DutyTrackChange
      end
    end
    object NotesGroup: TGroupBox
      Left = 14
      Top = 300
      Width = 352
      Height = 84
      Caption = ' Quick notes '
      TabOrder = 2
      object NoteC4: TButton
        Left = 12
        Top = 26
        Width = 60
        Height = 42
        Caption = 'C4'
        TabOrder = 0
        Tag = 0
        OnClick = NoteClick
      end
      object NoteD4: TButton
        Left = 78
        Top = 26
        Width = 60
        Height = 42
        Caption = 'D4'
        TabOrder = 1
        Tag = 1
        OnClick = NoteClick
      end
      object NoteE4: TButton
        Left = 144
        Top = 26
        Width = 60
        Height = 42
        Caption = 'E4'
        TabOrder = 2
        Tag = 2
        OnClick = NoteClick
      end
      object NoteG4: TButton
        Left = 210
        Top = 26
        Width = 60
        Height = 42
        Caption = 'G4'
        TabOrder = 3
        Tag = 3
        OnClick = NoteClick
      end
      object NoteA4: TButton
        Left = 276
        Top = 26
        Width = 60
        Height = 42
        Caption = 'A4'
        TabOrder = 4
        Tag = 4
        OnClick = NoteClick
      end
    end
    object LfoGroup: TGroupBox
      Left = 14
      Top = 392
      Width = 352
      Height = 146
      Caption = ' Tremolo LFO '
      TabOrder = 3
      object LfoCheck: TCheckBox
        Left = 14
        Top = 22
        Width = 320
        Height = 22
        Caption = 'Enable (amplitude modulation)'
        TabOrder = 0
        OnClick = LfoCheckClick
      end
      object LfoRateLabel: TLabel
        Left = 14
        Top = 48
        Width = 320
        Height = 21
        Caption = 'Rate  4.0 Hz'
      end
      object LfoDepthLabel: TLabel
        Left = 14
        Top = 96
        Width = 320
        Height = 21
        Caption = 'Depth  60 %'
      end
      object LfoRateTrack: TTrackBar
        Left = 10
        Top = 66
        Width = 332
        Height = 28
        Anchors = [akLeft, akTop, akRight]
        Max = 80
        Min = 1
        Position = 40
        TabOrder = 1
        TickStyle = tsNone
        OnChange = LfoTrackChange
      end
      object LfoDepthTrack: TTrackBar
        Left = 10
        Top = 114
        Width = 332
        Height = 28
        Anchors = [akLeft, akTop, akRight]
        Max = 100
        Position = 60
        TabOrder = 2
        TickStyle = tsNone
        OnChange = LfoTrackChange
      end
    end
    object PlayButton: TButton
      Left = 14
      Top = 552
      Width = 168
      Height = 40
      Anchors = [akLeft, akBottom]
      Caption = 'Play'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 2105376
      Font.Height = -16
      Font.Name = 'Segoe UI'
      Font.Style = [fsBold]
      ParentFont = False
      TabOrder = 4
      OnClick = PlayButtonClick
    end
    object StopButton: TButton
      Left = 198
      Top = 552
      Width = 168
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
      TabOrder = 5
      OnClick = StopButtonClick
    end
  end
  object StagePanel: TPanel
    Left = 380
    Top = 124
    Width = 660
    Height = 610
    Align = alClient
    BevelOuter = bvNone
    Color = 16448251
    ParentBackground = False
    TabOrder = 2
    object ScopeCaption: TLabel
      Left = 0
      Top = 582
      Width = 660
      Height = 28
      Align = alBottom
      Alignment = taCenter
      Caption = 'latest callback block - what the generator produced'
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
      Width = 616
      Height = 554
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
