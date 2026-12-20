object _950_MiniAudioDemoCenter_Form: T_950_MiniAudioDemoCenter_Form
  Left = 0
  Top = 0
  Caption = 'miniaudio for Delphi - demo centre'
  ClientHeight = 700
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
      Width = 620
      Height = 31
      Caption = 'miniaudio for Delphi - four short lessons'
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
      Width = 640
      Height = 21
      Caption = 'Each lesson is one small program you can read end to end.'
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
        'What it is for: pick a lesson, read what it shows, then start it - t' +
        'his window only launches, it plays no sound.'#13#10'Click path: lesson i' +
        'n the list -> read the text on the right -> Start the lesson -> clos' +
        'e it and you are back here.'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 2105376
      Font.Height = -16
      Font.Name = 'Segoe UI'
      Font.Style = []
      ParentFont = False
      WordWrap = True
    end
    object WhereLabel: TLabel
      Left = 680
      Top = 12
      Width = 336
      Height = 21
      Anchors = [akTop, akRight]
      Alignment = taRightJustify
      Caption = 'folder'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 8421504
      Font.Height = -16
      Font.Name = 'Segoe UI'
      Font.Style = []
      ParentFont = False
    end
  end
  object InfoBar: TStatusBar
    Left = 0
    Top = 674
    Width = 1040
    Height = 26
    Panels = <>
    SimplePanel = True
    SimpleText = 'ready'
  end
  object LessonList: TListBox
    Left = 20
    Top = 140
    Width = 320
    Height = 420
    Anchors = [akLeft, akTop, akBottom]
    ItemHeight = 32
    TabOrder = 0
    OnClick = LessonListClick
  end
  object DetailTitle: TLabel
    Left = 360
    Top = 140
    Width = 660
    Height = 28
    Anchors = [akLeft, akTop, akRight]
    Caption = 'Lesson'
    Font.Charset = DEFAULT_CHARSET
    Font.Color = 2105376
    Font.Height = -21
    Font.Name = 'Segoe UI'
    Font.Style = [fsBold]
    ParentFont = False
  end
  object DetailMemo: TMemo
    Left = 360
    Top = 176
    Width = 660
    Height = 384
    Anchors = [akLeft, akTop, akRight, akBottom]
    BorderStyle = bsNone
    Color = 16448251
    ScrollBars = ssVertical
    TabOrder = 1
  end
  object RunButton: TButton
    Left = 20
    Top = 586
    Width = 220
    Height = 40
    Anchors = [akLeft, akBottom]
    Caption = 'Start the lesson'
    Font.Charset = DEFAULT_CHARSET
    Font.Color = 2105376
    Font.Height = -16
    Font.Name = 'Segoe UI'
    Font.Style = [fsBold]
    ParentFont = False
    TabOrder = 2
    OnClick = RunButtonClick
  end
  object OpenButton: TButton
    Left = 250
    Top = 586
    Width = 210
    Height = 40
    Anchors = [akLeft, akBottom]
    Caption = 'Open output folder'
    TabOrder = 3
    OnClick = OpenButtonClick
  end
  object CloseButton: TButton
    Left = 920
    Top = 586
    Width = 100
    Height = 40
    Anchors = [akRight, akBottom]
    Caption = 'Close'
    TabOrder = 4
    OnClick = CloseButtonClick
  end
end
