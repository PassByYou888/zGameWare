object DocReconForm: TDocReconForm
  Left = 0
  Top = 0
  Caption = #21333#25454#23548#20837#26680#23545
  ClientHeight = 700
  ClientWidth = 1020
  Color = clBtnFace
  Font.Charset = DEFAULT_CHARSET
  Font.Color = clWindowText
  Font.Height = -16
  Font.Name = 'Microsoft YaHei UI'
  Font.Style = []
  OldCreateOrder = False
  Position = poScreenCenter
  Constraints.MinHeight = 620
  Constraints.MinWidth = 1028
  OnCreate = FormCreate
  OnClose = FormClose
  object pnlTop: TPanel
    Left = 0
    Top = 0
    Width = 1020
    Height = 122
    Align = alTop
    BevelOuter = bvNone
    Color = clWhite
    ParentBackground = False
    TabOrder = 0
    object lblTitle: TLabel
      Left = 24
      Top = 14
      Width = 200
      Height = 34
      Caption = #21333#25454#23548#20837#26680#23545
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -26
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object lblPurpose: TLabel
      Left = 24
      Top = 58
      Width = 960
      Height = 24
      AutoSize = False
      Caption = #21516#19968#20221#21333#25454#23548#20004#27425#19981#20250#37325#22797#20837#36134#65307#23548#21040#19968#21322#26029#30005#19981#20250#30041#19979#21322#25130#25968#25454#65307#25991#20214#21512#35745#23545#19981#19978#20250#24403#22330#26631#20986#26469#12290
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
      Width = 960
      Height = 22
      Caption = #24590#20040#29992#65306#28857#8220#20889#19968#24352#31034#20363#21333#25454#8221#65292#20877#28857#8220#23548#20837#8221#65307#20877#28857#19968#27425#8220#23548#20837#8221#65292#30475#30475#23427#24590#20040#25298#32477#37325#22797#12290
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clNavy
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
    end
  end
  object pnlMid: TPanel
    Left = 0
    Top = 122
    Width = 1020
    Height = 88
    Align = alTop
    BevelOuter = bvNone
    TabOrder = 1
    object lblStat: TLabel
      Left = 24
      Top = 54
      Width = 960
      Height = 24
      Caption = #36824#27809#26377#23548#20837#36807
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -18
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object edFile: TEdit
      Left = 24
      Top = 12
      Width = 600
      Height = 30
      Anchors = [akLeft, akTop, akRight]
      TabOrder = 0
      Text = 'invoice_sample.csv'
    end
    object btnSample: TButton
      Left = 640
      Top = 12
      Width = 150
      Height = 30
      Anchors = [akTop, akRight]
      Caption = #20889#19968#24352#31034#20363#21333#25454
      TabOrder = 1
      OnClick = On_Sample
    end
    object btnImport: TButton
      Left = 806
      Top = 12
      Width = 140
      Height = 30
      Anchors = [akTop, akRight]
      Caption = #23548#20837
      Default = True
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
      TabOrder = 2
      OnClick = On_Import
    end
  end
  object sbStatus: TStatusBar
    Left = 0
    Top = 672
    Width = 1020
    Height = 28
    Align = alBottom
    Panels = <>
    SimplePanel = True
  end
  object mmoLog: TMemo
    Left = 0
    Top = 481
    Width = 1020
    Height = 200
    Align = alBottom
    BorderStyle = bsSingle
    Font.Charset = DEFAULT_CHARSET
    Font.Color = clWindowText
    Font.Height = -16
    Font.Name = 'Microsoft YaHei UI'
    Font.Style = []
    ParentFont = False
    ReadOnly = True
    ScrollBars = ssBoth
    TabOrder = 3
  end
  object sgResult: TStringGrid
    Left = 0
    Top = 210
    Width = 1020
    Height = 271
    Align = alClient
    ColCount = 7
    DefaultRowHeight = 24
    FixedCols = 0
    RowCount = 2
    Font.Charset = DEFAULT_CHARSET
    Font.Color = clWindowText
    Font.Height = -16
    Font.Name = 'Microsoft YaHei UI'
    Font.Style = []
    Options = [goFixedVertLine, goFixedHorzLine, goVertLine, goHorzLine, goRangeSelect, goRowSelect]
    ParentFont = False
    TabOrder = 4
  end
end
