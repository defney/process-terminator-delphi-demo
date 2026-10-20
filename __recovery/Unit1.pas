unit Unit1;

interface

uses
  Winapi.Windows, Winapi.Messages,
  System.SysUtils, System.Variants, System.Classes,
  System.JSON, System.IOUtils,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs,
  Vcl.StdCtrls, Vcl.ExtCtrls,
  Winapi.TlHelp32;

type
  TForm1 = class(TForm)
    btnApplyRules: TButton;
    memoLog: TMemo;
    tmrRuleMonitor: TTimer;
    procedure btnApplyRulesClick(Sender: TObject);
  private
    procedure CheckRules(
      const ClearLog: Boolean;
      const LogAll: Boolean
    );
    procedure tmrRuleMonitorTimer(Sender: TObject);
  end;

var
  Form1: TForm1;

implementation

{$R *.dfm}

function GetJsonString(
  const JsonObject: TJSONObject;
  const FieldName: string
): string;
var
  JsonField: TJSONValue;
begin
  Result := '';

  JsonField := JsonObject.GetValue(FieldName);

  if Assigned(JsonField) and
     not (JsonField is TJSONNull) then
    Result := JsonField.Value;
end;

function GetJsonInteger(
  const JsonObject: TJSONObject;
  const FieldName: string
): Integer;
var
  TextValue: string;
begin
  Result := 0;
  TextValue := GetJsonString(JsonObject, FieldName);
  TryStrToInt(TextValue, Result);
end;

function TerminateProcessesByName(
  const ApplicationName: string;
  out FoundCount: Integer;
  out TerminatedCount: Integer
): Boolean;
var
  SnapshotHandle: THandle;
  ProcessEntry: TProcessEntry32;
  ProcessHandle: THandle;
begin
  FoundCount := 0;
  TerminatedCount := 0;
  Result := False;

  SnapshotHandle := CreateToolhelp32Snapshot(
    TH32CS_SNAPPROCESS,
    0
  );

  if SnapshotHandle = INVALID_HANDLE_VALUE then
    Exit;

  try
    ProcessEntry.dwSize := SizeOf(ProcessEntry);

    if Process32First(SnapshotHandle, ProcessEntry) then
    begin
      repeat
        if SameText(ProcessEntry.szExeFile, ApplicationName) then
        begin
          Inc(FoundCount);

          if ProcessEntry.th32ProcessID = GetCurrentProcessId then
            Continue;

          ProcessHandle := OpenProcess(
            PROCESS_TERMINATE,
            False,
            ProcessEntry.th32ProcessID
          );

          if ProcessHandle <> 0 then
          try
            if TerminateProcess(ProcessHandle, 1) then
              Inc(TerminatedCount);
          finally
            CloseHandle(ProcessHandle);
          end;
        end;
      until not Process32Next(SnapshotHandle, ProcessEntry);
    end;

    Result := True;
  finally
    CloseHandle(SnapshotHandle);
  end;
end;

procedure LoadTestContext(
  const RootObject: TJSONObject;
  out CurrentUserName: string;
  const CurrentGroups: TStrings
);
var
  ContextValue: TJSONValue;
  ContextObject: TJSONObject;
  GroupsValue: TJSONValue;
  GroupsArray: TJSONArray;
  I: Integer;
begin
  CurrentGroups.Clear;
  CurrentUserName := GetEnvironmentVariable('USERNAME');

  ContextValue := RootObject.GetValue('test_context');

  if not (ContextValue is TJSONObject) then
    Exit;

  ContextObject := ContextValue as TJSONObject;

  if GetJsonString(ContextObject, 'user') <> '' then
    CurrentUserName := GetJsonString(ContextObject, 'user');

  GroupsValue := ContextObject.GetValue('groups');

  if GroupsValue is TJSONArray then
  begin
    GroupsArray := GroupsValue as TJSONArray;

    for I := 0 to GroupsArray.Count - 1 do
      CurrentGroups.Add(GroupsArray.Items[I].Value);
  end;
end;

function FindBestRuleInScope(
  const Rules: TJSONArray;
  const ApplicationName: string;
  const ScopeName: string;
  const CurrentUserName: string;
  const CurrentGroups: TStrings
): TJSONObject;
var
  I: Integer;
  Rule: TJSONObject;
  RuleApplication: string;
  RuleScope: string;
  RuleTarget: string;
  RulePriority: Integer;
  BestPriority: Integer;
begin
  Result := nil;
  BestPriority := Low(Integer);

  for I := 0 to Rules.Count - 1 do
  begin
    Rule := Rules.Items[I] as TJSONObject;

    RuleApplication := GetJsonString(Rule, 'application');
    RuleScope := GetJsonString(Rule, 'scope');
    RuleTarget := GetJsonString(Rule, 'target');

    if not SameText(RuleApplication, ApplicationName) then
      Continue;

    if not SameText(RuleScope, ScopeName) then
      Continue;

    if SameText(ScopeName, 'User') and
       not SameText(RuleTarget, CurrentUserName) then
      Continue;

    if SameText(ScopeName, 'Group') and
       (CurrentGroups.IndexOf(RuleTarget) < 0) then
      Continue;

    RulePriority := GetJsonInteger(Rule, 'priority');

    if RulePriority > BestPriority then
    begin
      BestPriority := RulePriority;
      Result := Rule;
    end;
  end;
end;

function FindEffectiveRule(
  const Rules: TJSONArray;
  const ApplicationName: string;
  const CurrentUserName: string;
  const CurrentGroups: TStrings
): TJSONObject;
begin
  Result := FindBestRuleInScope(
    Rules,
    ApplicationName,
    'User',
    CurrentUserName,
    CurrentGroups
  );

  if Assigned(Result) then
    Exit;

  Result := FindBestRuleInScope(
    Rules,
    ApplicationName,
    'Group',
    CurrentUserName,
    CurrentGroups
  );

  if Assigned(Result) then
    Exit;

  Result := FindBestRuleInScope(
    Rules,
    ApplicationName,
    'General',
    CurrentUserName,
    CurrentGroups
  );
end;

procedure TForm1.CheckRules(
  const ClearLog: Boolean;
  const LogAll: Boolean
);
var
  RulesFileName: string;
  JsonText: string;
  JsonValue: TJSONValue;
  RootObject: TJSONObject;
  RulesValue: TJSONValue;
  Rules: TJSONArray;
  CurrentGroups: TStringList;
  CurrentUserName: string;
  ApplicationNames: TStringList;
  I: Integer;
  Rule: TJSONObject;
  ApplicationName: string;
  EffectiveRule: TJSONObject;
  ActionName: string;
  ScopeName: string;
  FoundCount: Integer;
  TerminatedCount: Integer;
begin
  if ClearLog then
    memoLog.Clear;

  RulesFileName := TPath.Combine(
    ExtractFilePath(ParamStr(0)),
    'rules.json'
  );

  if not FileExists(RulesFileName) then
  begin
    memoLog.Lines.Add('rules.json was not found.');
    Exit;
  end;

  JsonValue := nil;
  CurrentGroups := TStringList.Create;
  ApplicationNames := TStringList.Create;

  try
    CurrentGroups.CaseSensitive := False;

    ApplicationNames.CaseSensitive := False;
    ApplicationNames.Sorted := True;
    ApplicationNames.Duplicates := dupIgnore;

    try
      JsonText := TFile.ReadAllText(RulesFileName, TEncoding.UTF8);
      JsonValue := TJSONObject.ParseJSONValue(JsonText);

      if not (JsonValue is TJSONObject) then
      begin
        memoLog.Lines.Add('Invalid JSON format.');
        Exit;
      end;

      RootObject := JsonValue as TJSONObject;
      RulesValue := RootObject.GetValue('rules');

      if not (RulesValue is TJSONArray) then
      begin
        memoLog.Lines.Add('No rules array found.');
        Exit;
      end;

      Rules := RulesValue as TJSONArray;

      LoadTestContext(
        RootObject,
        CurrentUserName,
        CurrentGroups
      );

      if LogAll then
      begin
        memoLog.Lines.Add('Current user: ' + CurrentUserName);
        memoLog.Lines.Add('Groups: ' + CurrentGroups.CommaText);
        memoLog.Lines.Add('');
      end;

      for I := 0 to Rules.Count - 1 do
      begin
        Rule := Rules.Items[I] as TJSONObject;
        ApplicationName := GetJsonString(Rule, 'application');

        if ApplicationName <> '' then
          ApplicationNames.Add(ApplicationName);
      end;

      for I := 0 to ApplicationNames.Count - 1 do
      begin
        ApplicationName := ApplicationNames[I];

        EffectiveRule := FindEffectiveRule(
          Rules,
          ApplicationName,
          CurrentUserName,
          CurrentGroups
        );

        if not Assigned(EffectiveRule) then
          Continue;

        ActionName := GetJsonString(EffectiveRule, 'action');
        ScopeName := GetJsonString(EffectiveRule, 'scope');

        if SameText(ActionName, 'Allow') then
        begin
          if LogAll then
            memoLog.Lines.Add(
              'Allowed: ' + ApplicationName +
              ' | Scope: ' + ScopeName
            );

          Continue;
        end;

        if SameText(ActionName, 'Terminate') then
        begin
          TerminateProcessesByName(
            ApplicationName,
            FoundCount,
            TerminatedCount
          );

          if FoundCount = 0 then
          begin
            if LogAll then
              memoLog.Lines.Add(
                'Not running: ' + ApplicationName +
                ' | Scope: ' + ScopeName
              );
          end
          else if TerminatedCount > 0 then
            memoLog.Lines.Add(
              'Terminated: ' + ApplicationName +
              ' | Scope: ' + ScopeName
            )
          else
            memoLog.Lines.Add(
              'Could not terminate: ' + ApplicationName
            );
        end;
      end;

    except
      on E: Exception do
        memoLog.Lines.Add('Error: ' + E.Message);
    end;

  finally
    ApplicationNames.Free;
    CurrentGroups.Free;
    JsonValue.Free;
  end;
end;

procedure TForm1.btnApplyRulesClick(Sender: TObject);
begin
  CheckRules(True, True);

  tmrRuleMonitor.Interval := 2000;
  tmrRuleMonitor.OnTimer := tmrRuleMonitorTimer;
  tmrRuleMonitor.Enabled := True;

  btnApplyRules.Caption := 'Monitoring Active';
  btnApplyRules.Enabled := False;

  memoLog.Lines.Add('');
  memoLog.Lines.Add('Monitoring started. Interval: 2 seconds.');
end;

procedure TForm1.tmrRuleMonitorTimer(Sender: TObject);
begin
  CheckRules(False, False);
end;

end.
