[Code]
var
  UIActive: Boolean;
  UITimer: Longword;
  UINextImage: String;
  UISidebar, UIProgressTrack, UIProgressFill: TPanel;
  UITitle, UIDescription, UIPercent, UIStatus, UIFilename: TLabel;
  UIReadyDir, UIReadyDesktop, UIFinishedDir: TLabel;
  UISteps: array[0..4] of TLabel;
  UIStepPanels: array[0..4] of TPanel;
  UINext, UIBack, UICancel, UIBrowse: TBitmapButton;
  UIAccept, UIDecline, UIDesktop, UILaunch: TBitmapButton;
  UILaunchCard: TPanel;
  UILicenseText, UIInfoText: TNewMemo;

function UICreateRoundRectRgn(X1, Y1, X2, Y2, W, H: Integer): LongInt;
external 'CreateRoundRectRgn@gdi32.dll stdcall';

function UISetWindowRgn(Wnd, Rgn: LongInt; Redraw: Integer): Integer;
external 'SetWindowRgn@user32.dll stdcall';

function UIDwmSetWindowAttribute(Wnd: LongInt; Attr: LongInt; var Value: LongInt; Size: LongInt): LongInt;
external 'DwmSetWindowAttribute@dwmapi.dll stdcall delayload';

function UISetWindowTheme(Wnd: LongInt; AppName, IdList: String): LongInt;
external 'SetWindowTheme@uxtheme.dll stdcall delayload';

function UISetTimer(Wnd, ID, Elapse, TimerFunc: Longword): Longword;
external 'SetTimer@user32.dll stdcall';

function UIKillTimer(Wnd, ID: Longword): Bool;
external 'KillTimer@user32.dll stdcall';

function UIC(const Hex: String): TColor;
begin
  Result := StrToColor(Hex);
end;

procedure UIPlace(C: TControl; P: TWinControl; X, Y, W, H: Integer);
begin
  C.Parent := P;
  C.SetBounds(ScaleX(X), ScaleY(Y), ScaleX(W), ScaleY(H));
end;

procedure UIFont(F: TFont; Size: Integer; Color: TColor; Bold: Boolean);
begin
  F.Name := 'Segoe UI';
  F.Size := Size;
  F.Color := Color;
  if Bold then
    F.Style := [fsBold]
  else
    F.Style := [];
end;

procedure UIRound(C: TWinControl; Radius: Integer);
var
  Rgn: LongInt;
begin
  Rgn := UICreateRoundRectRgn(0, 0, C.Width + 1, C.Height + 1, ScaleX(Radius), ScaleY(Radius));
  UISetWindowRgn(C.Handle, Rgn, 1);
end;

function UIPanel(P: TWinControl; X, Y, W, H: Integer; Color: TColor): TPanel;
begin
  Result := TPanel.Create(WizardForm);
  Result.BevelOuter := bvNone;
  Result.BevelInner := bvNone;
  Result.ParentBackground := False;
  Result.ParentColor := False;
  Result.Color := Color;
  Result.Caption := '';
  UIPlace(Result, P, X, Y, W, H);
end;

function UICard(P: TWinControl; X, Y, W, H: Integer): TPanel;
var
  Border: TPanel;
begin
  Border := UIPanel(P, X, Y, W, H, UIC('#443454'));
  UIRound(Border, 18);
  Result := TPanel.Create(WizardForm);
  Result.Parent := Border;
  Result.BevelOuter := bvNone;
  Result.BevelInner := bvNone;
  Result.ParentBackground := False;
  Result.ParentColor := False;
  Result.Color := UIC('#261c32');
  Result.Caption := '';
  Result.SetBounds(1, 1, Border.Width - 2, Border.Height - 2);
  UIRound(Result, 16);
end;

function UILabel(P: TWinControl; const Caption: String; X, Y, W, H, Size: Integer; Color: TColor; Bold: Boolean): TLabel;
begin
  Result := TLabel.Create(WizardForm);
  Result.Parent := P;
  Result.AutoSize := False;
  Result.WordWrap := True;
  Result.ShowAccelChar := False;
  Result.Transparent := True;
  UIFont(Result.Font, Size, Color, Bold);
  Result.Caption := Caption;
  UIPlace(Result, P, X, Y, W, H);
end;

function UIAsset(const Name: String): String;
begin
  Result := ExpandConstant('{tmp}\playlog-' + Name + '.png');
  if not FileExists(Result) then
    ExtractTemporaryFile('playlog-' + Name + '.png');
end;

function UIImage(P: TWinControl; const Name: String; X, Y, W, H: Integer; Back: TColor): TBitmapImage;
begin
  Result := TBitmapImage.Create(WizardForm);
  Result.AutoSize := False;
  Result.Center := True;
  Result.Stretch := True;
  Result.BackColor := Back;
  Result.PngImage.LoadFromFile(UIAsset(Name));
  UIPlace(Result, P, X, Y, W, H);
end;

procedure UISetButtonImage(B: TBitmapButton; const Name: String);
begin
  B.PngImage.LoadFromFile(UIAsset(Name));
end;

function UIButton(P: TWinControl; const Name, Caption: String; X, Y, W, H: Integer; Back: TColor): TBitmapButton;
begin
  Result := TBitmapButton.Create(WizardForm);
  Result.AutoSize := False;
  Result.Center := True;
  Result.Stretch := True;
  Result.BackColor := Back;
  Result.Caption := Caption;
  Result.Hint := Caption;
  Result.ShowHint := False;
  Result.Cursor := crHand;
  UISetButtonImage(Result, Name);
  UIPlace(Result, P, X - 2, Y - 2, W + 4, H + 4);
end;

function UIMemo(P: TWinControl; const Text: String; X, Y, W, H: Integer): TNewMemo;
begin
  Result := TNewMemo.Create(WizardForm);
  Result.Parent := P;
  Result.BorderStyle := bsNone;
  Result.Color := UIC('#261c32');
  UIFont(Result.Font, 10, UIC('#f5eefb'), False);
  Result.ReadOnly := True;
  Result.WordWrap := True;
  Result.ScrollBars := ssVertical;
  Result.Text := Text;
  UIPlace(Result, P, X, Y, W, H);
  UISetWindowTheme(Result.Handle, 'DarkMode_Explorer', '');
end;

procedure UISyncNavigation;
var
  Name: String;
begin
  UINext.Visible := WizardForm.NextButton.Visible;
  UINext.Enabled := WizardForm.NextButton.Enabled;
  UIBack.Visible := WizardForm.BackButton.Visible;
  UIBack.Enabled := WizardForm.BackButton.Enabled;
  UICancel.Visible := WizardForm.CancelButton.Visible;
  UICancel.Enabled := WizardForm.CancelButton.Enabled;

  Name := 'btn-next';
  case WizardForm.CurPageID of
    wpWelcome: Name := 'btn-start';
    wpReady: Name := 'btn-install';
    wpFinished: Name := 'btn-finish';
  end;
  if WizardForm.NextButton.Caption = SetupMessage(msgButtonFinish) then
    Name := 'btn-finish';
  if not UINext.Enabled then
    Name := 'btn-next-disabled';
  if UINextImage <> Name then
  begin
    UISetButtonImage(UINext, Name);
    UINextImage := Name;
  end;

  case WizardForm.CurPageID of
    wpWelcome: UINext.Caption := 'Get started';
    wpReady: UINext.Caption := 'Install Playlog';
    wpFinished: UINext.Caption := 'Finish';
  else
    UINext.Caption := 'Continue';
  end;
end;

procedure UINextClick(Sender: TObject);
begin
  if WizardForm.NextButton.Enabled and WizardForm.NextButton.Visible then
  begin
    if WizardForm.CurPageID = wpFinished then
    begin
      UIActive := False;
      WizardForm.NextButton.OnClick(WizardForm.NextButton);
      Exit;
    end;
    WizardForm.NextButton.OnClick(WizardForm.NextButton);
  end;
  if UIActive then
    UISyncNavigation;
end;

procedure UIBackClick(Sender: TObject);
begin
  if WizardForm.BackButton.Enabled and WizardForm.BackButton.Visible then
    WizardForm.BackButton.OnClick(WizardForm.BackButton);
  UISyncNavigation;
end;

procedure UICancelClick(Sender: TObject);
begin
  if WizardForm.CancelButton.Enabled and WizardForm.CancelButton.Visible then
    WizardForm.CancelButton.OnClick(WizardForm.CancelButton);
  UISyncNavigation;
end;

procedure UIBrowseClick(Sender: TObject);
begin
  WizardForm.DirBrowseButton.OnClick(WizardForm.DirBrowseButton);
end;

procedure UISyncChoices;
begin
  if WizardForm.LicenseAcceptedRadio.Checked then
    UISetButtonImage(UIAccept, 'radio-on')
  else
    UISetButtonImage(UIAccept, 'radio-off');
  if WizardForm.LicenseNotAcceptedRadio.Checked then
    UISetButtonImage(UIDecline, 'radio-on')
  else
    UISetButtonImage(UIDecline, 'radio-off');

  if WizardIsTaskSelected('desktopicon') then
    UISetButtonImage(UIDesktop, 'on')
  else
    UISetButtonImage(UIDesktop, 'off');

  if WizardForm.RunList.Items.Count > 0 then
  begin
    if WizardForm.RunList.Checked[0] then
      UISetButtonImage(UILaunch, 'on')
    else
      UISetButtonImage(UILaunch, 'off');
  end;
end;

procedure UIAcceptClick(Sender: TObject);
begin
  WizardForm.LicenseAcceptedRadio.Checked := True;
  UISyncChoices;
  UISyncNavigation;
end;

procedure UIDeclineClick(Sender: TObject);
begin
  WizardForm.LicenseNotAcceptedRadio.Checked := True;
  UISyncChoices;
  UISyncNavigation;
end;

procedure UIDesktopClick(Sender: TObject);
begin
  if WizardIsTaskSelected('desktopicon') then
    WizardSelectTasks('!desktopicon')
  else
    WizardSelectTasks('desktopicon');
  UISyncChoices;
end;

procedure UILaunchClick(Sender: TObject);
begin
  if WizardForm.RunList.Items.Count > 0 then
    WizardForm.RunList.Checked[0] := not WizardForm.RunList.Checked[0];
  UISyncChoices;
end;

procedure UIKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key = 13 then
  begin
    Key := 0;
    UINextClick(Sender);
  end
  else if Key = 27 then
  begin
    Key := 0;
    UICancelClick(Sender);
  end;
end;

procedure UIRadio(R: TNewRadioButton; P: TWinControl; X, Y, W: Integer);
begin
  R.Anchors := [akLeft, akTop];
  UIPlace(R, P, X, Y, W, 24);
  R.ParentColor := False;
  R.Color := UIC('#120e18');
  UIFont(R.Font, 10, UIC('#f5eefb'), False);
end;

procedure UIHideOriginal(P: TWinControl);
var
  I: Integer;
begin
  for I := 0 to P.ControlCount - 1 do
    P.Controls[I].Visible := False;
end;

function UIChoice(P: TWinControl; X, Y, W: Integer; const Image, Caption, Detail: String): TBitmapButton;
var
  C: TPanel;
begin
  C := UICard(P, X, Y, W, 72);
  Result := UIButton(C, Image, Caption, 18, 24, 22, 22, UIC('#261c32'));
  UILabel(C, Caption, 54, 14, W - 72, 22, 11, UIC('#f5eefb'), True);
  UILabel(C, Detail, 54, 38, W - 72, 22, 9, UIC('#b7a6ca'), False);
end;

procedure UIConnectChoice(B: TBitmapButton; Handler: TNotifyEvent);
var
  I: Integer;
  C: TControl;
begin
  B.OnClick := Handler;
  TPanel(B.Parent).Cursor := crHand;
  TPanel(B.Parent).OnClick := Handler;
  for I := 0 to B.Parent.ControlCount - 1 do
  begin
    C := B.Parent.Controls[I];
    if C is TLabel then
    begin
      TLabel(C).Cursor := crHand;
      TLabel(C).OnClick := Handler;
    end;
  end;
end;

procedure InitializeWizard;
var
  I, Dark: Integer;
  C, Fixed: TPanel;
  P: TNewNotebookPage;
  L: TLabel;
begin
  UIActive := False;
  { Silent installs and high-contrast mode retain Inno Setup's native controls. }
  if WizardSilent or HighContrastActive then
    Exit;

  with WizardForm do
  begin
    Caption := 'Playlog Setup';
    Color := UIC('#120e18');
    UIFont(Font, 10, UIC('#f5eefb'), False);

    OuterNotebook.Anchors := [akLeft, akTop];
    InnerNotebook.Anchors := [akLeft, akTop];
    MainPanel.Anchors := [akLeft, akTop];
    BackButton.Anchors := [akLeft, akTop];
    NextButton.Anchors := [akLeft, akTop];
    CancelButton.Anchors := [akLeft, akTop];
    Bevel.Visible := False;
    Bevel1.Visible := False;
    BeveledLabel.Visible := False;
    MainPanel.Visible := False;

    ClientWidth := ScaleX(800);
    ClientHeight := ScaleY(520);

    UISidebar := UIPanel(WizardForm, 0, 0, 204, 520, UIC('#1b1526'));
    UIImage(UISidebar, 'logo', 20, 28, 40, 40, UIC('#1b1526'));
    UILabel(UISidebar, 'Playlog', 70, 27, 120, 28, 16, UIC('#f5eefb'), True);
    UILabel(UISidebar, 'LOCAL LIBRARY', 72, 54, 120, 18, 7, UIC('#b7a6ca'), False);

    UILabel(UISidebar, 'SETUP', 24, 126, 156, 18, 8, UIC('#b7a6ca'), True);
    for I := 0 to 4 do
    begin
      UIStepPanels[I] := UIPanel(UISidebar, 14, 154 + I * 46, 176, 38, UIC('#1b1526'));
      UIRound(UIStepPanels[I], 12);
      UISteps[I] := UILabel(UIStepPanels[I], '', 12, 0, 156, 38, 10, UIC('#b7a6ca'), False);
      UISteps[I].Layout := tlCenter;
    end;
    UISteps[0].Caption := '01    Welcome';
    UISteps[1].Caption := '02    License and info';
    UISteps[2].Caption := '03    Options';
    UISteps[3].Caption := '04    Install';
    UISteps[4].Caption := '05    Finish';

    UIPanel(UISidebar, 22, 456, 160, 1, UIC('#443454'));
    UILabel(UISidebar, 'Playlog {#MyAppVersion}', 22, 476, 160, 22, 9, UIC('#b7a6ca'), False);

    UITitle := UILabel(WizardForm, '', 236, 30, 532, 44, 21, UIC('#f5eefb'), True);
    UIDescription := UILabel(WizardForm, '', 236, 78, 532, 38, 10, UIC('#b7a6ca'), False);

    UIPlace(OuterNotebook, WizardForm, 236, 122, 532, 326);
    for I := 0 to OuterNotebook.PageCount - 1 do
    begin
      P := OuterNotebook.Pages[I];
      P.ParentBackground := False;
      P.Color := UIC('#120e18');
    end;
    UIPlace(InnerNotebook, InnerPage, 0, 0, 532, 326);
    for I := 0 to InnerNotebook.PageCount - 1 do
    begin
      P := InnerNotebook.Pages[I];
      P.ParentBackground := False;
      P.Color := UIC('#120e18');
    end;

    { Welcome }
    UIHideOriginal(WelcomePage);
    UIImage(WelcomePage, 'library', 0, 0, 532, 190, UIC('#120e18'));
    C := UICard(WelcomePage, 0, 204, 258, 112);
    UILabel(C, 'Your games, together', 18, 18, 222, 24, 11, UIC('#f5eefb'), True);
    UILabel(C, 'Keep your game library and playtime in one place.', 18, 46, 222, 50, 10, UIC('#b7a6ca'), False);
    C := UICard(WelcomePage, 274, 204, 258, 112);
    UILabel(C, 'Installed for your account', 18, 18, 222, 24, 11, UIC('#f5eefb'), True);
    UILabel(C, 'Playlog installs for the current Windows user.', 18, 46, 222, 50, 10, UIC('#b7a6ca'), False);

    { License }
    C := UICard(LicensePage, 0, 0, 532, 204);
    UILicenseText := UIMemo(C, LicenseMemo.Text, 16, 14, 498, 174);
    UILicenseText.ScrollBars := ssNone;
    LicenseMemo.Visible := False;
    LicenseLabel1.Visible := False;

    C := UICard(LicensePage, 0, 216, 532, 48);
    UIAccept := UIButton(C, 'radio-off', 'I accept the agreement', 16, 12, 22, 22, UIC('#261c32'));
    UILabel(C, 'I accept the agreement', 50, 13, 450, 24, 10, UIC('#f5eefb'), False);
    UIConnectChoice(UIAccept, @UIAcceptClick);

    C := UICard(LicensePage, 0, 272, 532, 48);
    UIDecline := UIButton(C, 'radio-on', 'I do not accept the agreement', 16, 12, 22, 22, UIC('#261c32'));
    UILabel(C, 'I do not accept the agreement', 50, 13, 450, 24, 10, UIC('#f5eefb'), False);
    UIConnectChoice(UIDecline, @UIDeclineClick);
    LicenseAcceptedRadio.Visible := False;
    LicenseNotAcceptedRadio.Visible := False;

    { Information }
    C := UICard(InfoBeforePage, 0, 0, 532, 320);
    UIInfoText := UIMemo(C, InfoBeforeMemo.Text, 16, 14, 498, 290);
    InfoBeforeMemo.Visible := False;
    InfoBeforeClickLabel.Visible := False;

    { Destination }
    UIHideOriginal(SelectDirPage);
    C := UICard(SelectDirPage, 0, 0, 532, 150);
    UILabel(C, 'Install location', 18, 18, 494, 24, 11, UIC('#f5eefb'), True);
    Fixed := UIPanel(C, 18, 52, 374, 40, UIC('#180f22'));
    UIRound(Fixed, 10);
    DirEdit.Anchors := [akLeft, akTop];
    DirEdit.BorderStyle := bsNone;
    DirEdit.Color := UIC('#180f22');
    UIFont(DirEdit.Font, 10, UIC('#f5eefb'), False);
    UIPlace(DirEdit, Fixed, 12, 10, 350, 22);
    DirEdit.Visible := True;
    UIBrowse := UIButton(C, 'btn-browse', 'Browse for install location', 406, 52, 104, 40, UIC('#261c32'));
    UIBrowse.OnClick := @UIBrowseClick;

    DiskSpaceLabel.Anchors := [akLeft, akTop];
    UIPlace(DiskSpaceLabel, C, 18, 106, 494, 32);
    DiskSpaceLabel.ParentColor := False;
    DiskSpaceLabel.Color := UIC('#261c32');
    UIFont(DiskSpaceLabel.Font, 9, UIC('#b7a6ca'), False);
    DiskSpaceLabel.Visible := True;

    C := UICard(SelectDirPage, 0, 166, 532, 72);
    UIImage(C, 'fixed', 18, 24, 22, 22, UIC('#261c32'));
    UILabel(C, 'Start menu shortcuts', 54, 14, 458, 22, 11, UIC('#f5eefb'), True);
    UILabel(C, 'Includes Playlog and Uninstall Playlog.', 54, 38, 458, 22, 9, UIC('#b7a6ca'), False);
    UILabel(SelectDirPage, 'You can choose whether to add a desktop shortcut on the next page.', 2, 254, 528, 42, 10, UIC('#b7a6ca'), False);

    { Shortcuts }
    UIHideOriginal(SelectTasksPage);
    C := UICard(SelectTasksPage, 0, 0, 532, 72);
    UIImage(C, 'fixed', 18, 24, 22, 22, UIC('#261c32'));
    UILabel(C, 'Start menu shortcuts', 54, 14, 458, 22, 11, UIC('#f5eefb'), True);
    UILabel(C, 'Includes Playlog and Uninstall Playlog.', 54, 38, 458, 22, 9, UIC('#b7a6ca'), False);
    UIDesktop := UIChoice(SelectTasksPage, 0, 86, 532, 'off', 'Create a desktop shortcut', 'Add a Playlog shortcut to your desktop.');
    UIConnectChoice(UIDesktop, @UIDesktopClick);
    C := UICard(SelectTasksPage, 0, 174, 532, 100);
    UILabel(C, 'Start with Windows', 18, 16, 494, 24, 11, UIC('#f5eefb'), True);
    UILabel(C, 'You can change whether Playlog starts with Windows in the app settings.', 18, 44, 494, 42, 10, UIC('#b7a6ca'), False);

    { Ready }
    UIHideOriginal(ReadyPage);
    C := UICard(ReadyPage, 0, 0, 532, 112);
    UILabel(C, 'INSTALL LOCATION', 18, 18, 494, 20, 8, UIC('#d9a4ff'), True);
    UIReadyDir := UILabel(C, '', 18, 44, 494, 52, 11, UIC('#f5eefb'), False);
    C := UICard(ReadyPage, 0, 126, 532, 112);
    UILabel(C, 'SHORTCUTS', 18, 18, 494, 20, 8, UIC('#d9a4ff'), True);
    UILabel(C, 'Start menu: Playlog and Uninstall Playlog', 18, 42, 494, 24, 10, UIC('#f5eefb'), False);
    UIReadyDesktop := UILabel(C, '', 18, 70, 494, 24, 10, UIC('#b7a6ca'), False);

    { Preparing: retain the original controls and their visibility. }
    PreparingLabel.Anchors := [akLeft, akTop];
    PreparingMemo.Anchors := [akLeft, akTop];
    PreparingLabel.ParentColor := False;
    PreparingLabel.Color := UIC('#120e18');
    UIFont(PreparingLabel.Font, 10, UIC('#f5eefb'), False);
    PreparingMemo.BorderStyle := bsNone;
    PreparingMemo.Color := UIC('#261c32');
    PreparingMemo.WordWrap := True;
    PreparingMemo.ScrollBars := ssVertical;
    UIFont(PreparingMemo.Font, 10, UIC('#f5eefb'), False);

    { Progress }
    UIHideOriginal(InstallingPage);
    C := UICard(InstallingPage, 0, 0, 532, 220);
    UILabel(C, 'INSTALLATION PROGRESS', 22, 22, 486, 20, 8, UIC('#d9a4ff'), True);
    UIPercent := UILabel(C, '0%', 22, 50, 486, 58, 30, UIC('#f5eefb'), True);
    UIProgressTrack := UIPanel(C, 22, 120, 486, 12, UIC('#443454'));
    UIRound(UIProgressTrack, 12);
    UIProgressFill := UIPanel(UIProgressTrack, 0, 0, 1, 12, UIC('#d9a4ff'));
    UIProgressFill.Visible := False;
    UIStatus := UILabel(C, 'Preparing to install Playlog...', 22, 148, 486, 24, 10, UIC('#f5eefb'), False);
    UIFilename := UILabel(C, '', 22, 176, 486, 24, 9, UIC('#b7a6ca'), False);
    UIFilename.WordWrap := False;
    UILabel(InstallingPage, 'Please wait while Setup copies the files and creates your shortcuts.', 2, 240, 528, 44, 10, UIC('#b7a6ca'), False);

    { Finished }
    WizardBitmapImage2.Visible := False;
    FinishedHeadingLabel.Visible := False;
    FinishedLabel.Visible := False;
    RunList.Visible := False;

    C := UICard(FinishedPage, 0, 0, 532, 124);
    UIImage(C, 'logo', 22, 30, 64, 64, UIC('#261c32'));
    UILabel(C, 'Playlog is installed', 106, 22, 402, 28, 13, UIC('#f5eefb'), True);
    UIFinishedDir := UILabel(C, '', 106, 54, 402, 54, 10, UIC('#b7a6ca'), False);

    UILaunch := UIChoice(FinishedPage, 0, 140, 532, 'on', 'Open Playlog', 'Open your library when Setup closes.');
    UIConnectChoice(UILaunch, @UILaunchClick);
    UILaunchCard := TPanel(UILaunch.Parent.Parent);

    UIRadio(YesRadio, FinishedPage, 4, 144, 520);
    UIRadio(NoRadio, FinishedPage, 4, 178, 520);

    L := UILabel(FinishedPage, 'You can remove Playlog at any time using Uninstall Playlog in the Start menu.', 2, 236, 528, 48, 10, UIC('#b7a6ca'), False);
    L.ShowAccelChar := False;

    { Footer }
    UIPanel(WizardForm, 204, 456, 596, 1, UIC('#3d304d'));
    UICancel := UIButton(WizardForm, 'btn-cancel', 'Cancel', 236, 468, 92, 40, UIC('#120e18'));
    UIBack := UIButton(WizardForm, 'btn-back', 'Back', 532, 468, 92, 40, UIC('#120e18'));
    UINext := UIButton(WizardForm, 'btn-start', 'Get started', 636, 468, 132, 40, UIC('#120e18'));
    UICancel.OnClick := @UICancelClick;
    UIBack.OnClick := @UIBackClick;
    UINext.OnClick := @UINextClick;

    NextButton.Visible := False;
    BackButton.Visible := False;
    CancelButton.Visible := False;

    KeyPreview := True;
    OnKeyDown := @UIKeyDown;
    Dark := 1;
    UIDwmSetWindowAttribute(Handle, 20, Dark, 4);
  end;
  UIActive := True;
end;

procedure UILayoutPreparing;
var
  Y: Integer;
begin
  with WizardForm do
  begin
    PreparingErrorBitmapImage.Visible := False;
    if (PreparingLabel.Left <> 0) or (PreparingLabel.Top <> 0) or
       (PreparingLabel.Width <> ScaleX(532)) then
      PreparingLabel.SetBounds(0, 0, ScaleX(532), PreparingLabel.Height);
    Y := PreparingLabel.Height + ScaleY(16);
    if PreparingMemo.Visible then
    begin
      if (PreparingMemo.Left <> 0) or (PreparingMemo.Top <> Y) or
         (PreparingMemo.Width <> ScaleX(532)) or (PreparingMemo.Height <> ScaleY(150)) then
        PreparingMemo.SetBounds(0, Y, ScaleX(532), ScaleY(150));
      Y := Y + ScaleY(166);
    end;
    if (PreparingYesRadio.Left <> 0) or (PreparingYesRadio.Top <> Y) then
      UIRadio(PreparingYesRadio, PreparingPage, 0, 0, 532);
    if (PreparingNoRadio.Left <> 0) or (PreparingNoRadio.Top <> Y + ScaleY(32)) then
      UIRadio(PreparingNoRadio, PreparingPage, 0, 0, 532);
    PreparingYesRadio.Top := Y;
    PreparingNoRadio.Top := Y + ScaleY(32);
  end;
end;

procedure UIHideNativeNavigation;
begin
  { Keep native buttons offscreen so their state remains available to the custom UI. }
  WizardForm.NextButton.Left := -ScaleX(2000);
  WizardForm.BackButton.Left := -ScaleX(2000);
  WizardForm.CancelButton.Left := -ScaleX(2000);
  WizardForm.NextButton.TabStop := False;
  WizardForm.BackButton.TabStop := False;
  WizardForm.CancelButton.TabStop := False;
end;

procedure UITimerProc(Wnd, Msg, ID, Tick: Longword);
begin
  if UIActive and (WizardForm <> nil) then
    if WizardForm.CurPageID = wpPreparing then
    begin
      UILayoutPreparing;
      UISyncNavigation;
    end;
end;

procedure DeinitializeSetup;
begin
  if UITimer <> 0 then
    UIKillTimer(0, UITimer);
end;

procedure CurPageChanged(CurPageID: Integer);
var
  I, Step: Integer;
begin
  if not UIActive then
    Exit;

  with WizardForm do
  begin
    BeveledLabel.Visible := False;
    UIHideNativeNavigation;
    Step := 0;
    UITitle.Caption := PageNameLabel.Caption;
    UIDescription.Caption := PageDescriptionLabel.Caption;

    if (CurPageID = wpPreparing) and (UITimer = 0) then
      UITimer := UISetTimer(0, 0, 100, CreateCallback(@UITimerProc));

    case CurPageID of
      wpWelcome:
        begin
          UITitle.Caption := 'Welcome to Playlog';
          UIDescription.Caption := 'Set up your personal game library and playtime tracker.';
          Step := 0;
        end;
      wpLicense:
        begin
          UITitle.Caption := 'License agreement';
          UIDescription.Caption := 'Read and accept the license agreement to continue.';
          Step := 1;
        end;
      wpInfoBefore:
        begin
          UITitle.Caption := 'About Playlog';
          UIDescription.Caption := 'A quick overview of Playlog before you install it.';
          Step := 1;
        end;
      wpSelectDir:
        begin
          UITitle.Caption := 'Choose install location';
          UIDescription.Caption := 'Select the folder where you want to install Playlog.';
          Step := 2;
        end;
      wpSelectTasks:
        begin
          UITitle.Caption := 'Choose your shortcuts';
          UIDescription.Caption := 'Choose how you want to open Playlog.';
          Step := 2;
        end;
      wpReady:
        begin
          ReadyMemo.Visible := False;
          ReadyLabel.Visible := False;
          UITitle.Caption := 'Ready to install';
          UIDescription.Caption := 'Review your choices, or go back to make changes.';
          UIReadyDir.Caption := WizardDirValue;
          if WizardIsTaskSelected('desktopicon') then
            UIReadyDesktop.Caption := 'Desktop shortcut: Yes'
          else
            UIReadyDesktop.Caption := 'Desktop shortcut: No';
          Step := 2;
        end;
      wpPreparing:
        begin
          UITitle.Caption := 'Preparing to install';
          UIDescription.Caption := 'Setup needs your attention before continuing.';
          Step := 3;
          UILayoutPreparing;
        end;
      wpInstalling:
        begin
          UITitle.Caption := 'Installing Playlog';
          UIDescription.Caption := 'Your library will be ready in a moment.';
          ActiveControl := nil;
          Step := 3;
        end;
      wpFinished:
        begin
          UITitle.Caption := 'You are all set';
          UIDescription.Caption := 'Playlog is ready to track your playtime.';
          UIFinishedDir.Caption := ExpandConstant('{app}');
          UILaunchCard.Visible := RunList.Visible and (RunList.Items.Count > 0);
          RunList.Visible := False;
          if YesRadio.Visible then
          begin
            UITitle.Caption := 'Restart to finish';
            UIDescription.Caption := 'Windows needs to restart to complete the installation.';
          end;
          Step := 4;
        end;
    end;

    for I := 0 to 4 do
    begin
      if I = Step then
      begin
        UIStepPanels[I].Color := UIC('#322642');
        UISteps[I].Font.Color := UIC('#d9a4ff');
        UISteps[I].Font.Style := [fsBold];
      end
      else
      begin
        UIStepPanels[I].Color := UIC('#1b1526');
        UISteps[I].Font.Color := UIC('#b7a6ca');
        UISteps[I].Font.Style := [];
      end;
    end;
    UISyncChoices;
    UISyncNavigation;
  end;
end;

procedure CurInstallProgressChanged(CurProgress, MaxProgress: Integer);
var
  Percent: Integer;
begin
  if not UIActive then
    Exit;
  Percent := 0;
  if MaxProgress > 0 then
    Percent := MulDiv(CurProgress, 100, MaxProgress);
  if Percent < 0 then Percent := 0;
  if Percent > 100 then Percent := 100;
  UIPercent.Caption := IntToStr(Percent) + '%';
  UIProgressFill.Width := MulDiv(UIProgressTrack.Width, Percent, 100);
  UIProgressFill.Visible := Percent > 0;
  UIStatus.Caption := WizardForm.StatusLabel.Caption;
  UIFilename.Caption := MinimizePathName(WizardForm.FilenameLabel.Caption, UIFilename.Font, UIFilename.Width);
  UISyncNavigation;
end;

