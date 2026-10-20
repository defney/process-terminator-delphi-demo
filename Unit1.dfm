object Form1: TForm1
  Left = 0
  Top = 0
  Caption = 'Form1'
  ClientHeight = 441
  ClientWidth = 624
  Color = clBtnFace
  Font.Charset = DEFAULT_CHARSET
  Font.Color = clWindowText
  Font.Height = -12
  Font.Name = 'Segoe UI'
  Font.Style = []
  TextHeight = 15
  object btnApplyRules: TButton
    Left = 488
    Top = 392
    Width = 75
    Height = 25
    Caption = 'Start Monitoring'
    TabOrder = 0
    OnClick = btnApplyRulesClick
  end
  object memoLog: TMemo
    Left = 40
    Top = 72
    Width = 537
    Height = 305
    Lines.Strings = (
      'memoLog')
    ReadOnly = True
    ScrollBars = ssVertical
    TabOrder = 1
  end
  object tmrRuleMonitor: TTimer
    Enabled = False
    Interval = 2000
    Left = 304
    Top = 224
  end
end
