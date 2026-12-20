object FabricDemoForm: TFabricDemoForm
  Left = 0
  Top = 0
  Caption = #24067#21305#29781#30133#26816#27979
  ClientHeight = 720
  ClientWidth = 1000
  Color = clBtnFace
  Font.Charset = DEFAULT_CHARSET
  Font.Color = clWindowText
  Font.Height = -16
  Font.Name = 'Microsoft YaHei UI'
  Font.Style = []
  OldCreateOrder = False
  Position = poScreenCenter
  Constraints.MinHeight = 700
  Constraints.MinWidth = 1016
  OnCreate = FormCreate
  OnClose = FormClose
  object pnlTop: TPanel
    Left = 0
    Top = 0
    Width = 1000
    Height = 122
    Align = alTop
    BevelOuter = bvNone
    Color = clWhite
    ParentBackground = False
    TabOrder = 0
    object lblTitle: TLabel
      Left = 24
      Top = 14
      Width = 220
      Height = 34
      Caption = #24067#21305#29781#30133#26816#27979
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -26
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object lblPain: TLabel
      Left = 24
      Top = 58
      Width = 940
      Height = 24
      AutoSize = False
      Caption = #19968#21488#26222#36890#30005#33041#12289#19968#24352#28783#31665#29031#29255#65292#23601#33021#26597#20986#29190#32447#12289#27745#28173#12289#25277#26681' '#8212#8212' '#19981#29992#26174#21345#65292#19981#29992#35757#32451#27169#22411#65292#27599#20010#21028#26029#37117#33021#23545#30528#20154#35828#28165#26970#12290
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clGray
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
    end
    object lblSteps: TLabel
      Left = 24
      Top = 88
      Width = 940
      Height = 22
      Caption = #24590#20040#29992#65306#20808#36873#19968#31181#24067#38754#65288#20154#36896#19968#22359#26377#29781#30133#30340#24067#65289#65292#20877#28857#8220#24320#22987#26816#27979#8221#65292#28982#21518#30475#21491#36793#30340#32467#35770#12290
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clNavy
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
    end
  end
  object pnlButtons: TPanel
    Left = 0
    Top = 122
    Width = 1000
    Height = 64
    Align = alTop
    BevelOuter = bvNone
    TabOrder = 1
    object btnWarp: TButton
      Left = 24
      Top = 12
      Width = 120
      Height = 40
      Caption = #29190#32447
      TabOrder = 0
      OnClick = On_Sample
    end
    object btnStain: TButton
      Left = 156
      Top = 12
      Width = 120
      Height = 40
      Caption = #27745#28173
      TabOrder = 1
      OnClick = On_Sample
    end
    object btnSnag: TButton
      Left = 288
      Top = 12
      Width = 120
      Height = 40
      Caption = #25277#26681
      TabOrder = 2
      OnClick = On_Sample
    end
    object btnClean: TButton
      Left = 420
      Top = 12
      Width = 120
      Height = 40
      Caption = #24178#20928#24067
      TabOrder = 3
      OnClick = On_Sample
    end
    object lblLegend: TLabel
      Left = 744
      Top = 22
      Width = 240
      Height = 22
      Anchors = [akTop, akRight]
      Caption = #32418#65309#29190#32447#12288#34013#65309#27745#28173#12288#32511#65309#25277#26681
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clGray
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
    end
    object btnDetect: TButton
      Left = 584
      Top = 12
      Width = 150
      Height = 40
      Caption = #24320#22987#26816#27979
      Default = True
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
      TabOrder = 4
      OnClick = On_Detect
    end
  end
  object sbStatus: TStatusBar
    Left = 0
    Top = 692
    Width = 1000
    Height = 28
    Align = alBottom
    Panels = <>
    SimplePanel = True
  end
  object pnlCard: TPanel
    Left = 640
    Top = 186
    Width = 360
    Height = 515
    Align = alRight
    BevelOuter = bvNone
    Color = 15330024
    ParentBackground = False
    TabOrder = 2
    object lblVerdict: TLabel
      Left = 20
      Top = 22
      Width = 320
      Height = 46
      Anchors = [akLeft, akTop, akRight]
      AutoSize = False
      Caption = #31561#24453#26816#27979
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clGray
      Font.Height = -32
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object lblSub: TLabel
      Left = 20
      Top = 80
      Width = 320
      Height = 44
      Anchors = [akLeft, akTop, akRight]
      AutoSize = False
      Caption = #32467#35770#20250#26174#31034#22312#36825#37324
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clGray
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      WordWrap = True
    end
    object mmoResult: TMemo
      Left = 16
      Top = 140
      Width = 328
      Height = 355
      Anchors = [akLeft, akTop, akRight, akBottom]
      BevelOuter = bvNone
      BorderStyle = bsNone
      Color = 15330024
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      ReadOnly = True
      ScrollBars = ssVertical
      TabOrder = 0
    end
  end
  object imgView: TImage
    Left = 0
    Top = 186
    Width = 640
    Height = 515
    Align = alClient
    Center = True
    Proportional = True
    Stretch = True
  end
end
