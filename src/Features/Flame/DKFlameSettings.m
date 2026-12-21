#import "DKFlameRuntime.h"
#import "DKInstagramAuthorView.h"
#import "DKSettings.h"
#import "DKKeys.h"
#import "DKUtils.h"

@interface DKFlamePanel : UITableViewController <UISearchBarDelegate>
@property(nonatomic, copy) NSString *owner, *text;
@property(nonatomic, strong) NSMutableSet *chosen;
@property(nonatomic, copy) NSArray<NSDictionary *> *friends, *filtered;
@property(nonatomic, strong) UISearchBar *search;
@property(nonatomic, strong) UIView *listHeader;
@property(nonatomic, strong) UISegmentedControl *page, *filter;
@property(nonatomic, strong) UIBarButtonItem *send, *batch, *reload;
@property(nonatomic, strong) UISwitch *enabled;
@property(nonatomic, strong) UIDatePicker *time;
@property(nonatomic, copy) NSString *hint;
@property(nonatomic, weak) UIViewController *anchor;
@property(nonatomic) BOOL controlEnabled;
@property(nonatomic, copy) NSDictionary *records;
@end

@implementation DKFlamePanel
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"自动续火花";
    self.tableView.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave target:self action:@selector(save)];
    self.search = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 54)];
    self.search.placeholder = @"搜索昵称或备注";
    self.search.delegate = self;
    self.search.searchBarStyle = UISearchBarStyleMinimal;
    self.search.searchTextField.textColor = UIColor.labelColor;
    self.page = [[UISegmentedControl alloc] initWithItems:@[@"火花好友", @"发送设置"]];
    self.page.selectedSegmentIndex = 0;
    [self.page addTarget:self action:@selector(changePage) forControlEvents:UIControlEventValueChanged];
    self.navigationItem.titleView = self.page;
    self.listHeader = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 100)];
    self.search.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.listHeader addSubview:self.search];
    self.filter = [[UISegmentedControl alloc] initWithItems:@[@"全部", @"已选", @"有火花"]];
    self.filter.selectedSegmentIndex = 0;
    self.filter.frame = CGRectMake(16, 58, self.listHeader.bounds.size.width - 32, 36);
    self.filter.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.filter addTarget:self action:@selector(filterChanged) forControlEvents:UIControlEventValueChanged];
    [self.listHeader addSubview:self.filter];
    self.tableView.tableHeaderView = self.listHeader;
    self.tableView.estimatedRowHeight = 62;
    self.tableView.rowHeight = UITableViewAutomaticDimension;

    self.reload = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refresh)];
    self.reload.accessibilityLabel = @"刷新好友列表";
    __weak typeof(self) weakSelf = self;
    UIAction *all = [UIAction actionWithTitle:@"选中列表中已确认的火花好友" image:[UIImage systemImageNamed:@"flame"]
                                  identifier:nil handler:^(__unused UIAction *a) { [weakSelf selectConfirmed]; }];
    UIAction *clear = [UIAction actionWithTitle:@"清空全部已选" image:[UIImage systemImageNamed:@"minus.circle"]
                                    identifier:nil handler:^(__unused UIAction *a) { [weakSelf clearSelection]; }];
    clear.attributes = UIMenuElementAttributesDestructive;
    self.batch = [[UIBarButtonItem alloc] initWithTitle:@"批量选择" menu:[UIMenu menuWithChildren:@[all, clear]]];
    self.send = [[UIBarButtonItem alloc] initWithTitle:@"立即续火花" style:UIBarButtonItemStyleDone target:self action:@selector(sendNow)];
    self.send.accessibilityHint = @"核对名单和文字，确认后发送";
    self.toolbarItems = @[self.reload, self.batch,
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil], self.send];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.enabled = [UISwitch new];
    self.enabled.accessibilityLabel = @"自动续火花";
    self.time = [UIDatePicker new];
    self.time.datePickerMode = UIDatePickerModeTime;
    self.time.preferredDatePickerStyle = UIDatePickerStyleCompact;
    [self.time sizeToFit];
    self.time.accessibilityLabel = @"每日发送时间";
    self.owner = DKFlameRuntime.shared.account;
    NSDictionary *state = [DKFlameRuntime.shared settingsFor:self.owner];
    self.controlEnabled = [state[@"controlKey"] length] > 0;
    self.enabled.on = [state[@"enabled"] boolValue];
    self.text = state[@"text"] ?: @"🔥";
    NSInteger m = [state[@"minute"] integerValue];
    self.time.date = [NSCalendar.currentCalendar dateBySettingHour:m/60 minute:m%60 second:0 ofDate:NSDate.date options:0] ?: NSDate.date;
    self.chosen = [NSMutableSet setWithArray:state[@"peers"] ?: @[]];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(statusChanged:) name:@"DYeFlameStatusChanged" object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(statusChanged:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(syncAppearance:) name:DKPluginAppearanceDidChangeNotification object:nil];
    [self refresh];
}

- (void)syncAppearance:(NSNotification *)note {
    DKSettingsApplyAppearance(self.navigationController, self.anchor);
    DKSettingsApplyAppearance(self, self.anchor);
    self.search.keyboardAppearance = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark
        ? UIKeyboardAppearanceDark : UIKeyboardAppearanceLight;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setToolbarHidden:self.page.selectedSegmentIndex == 1 animated:NO];
    [self syncAppearance:nil];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)message:(NSString *)message {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"自动续火花" message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (BOOL)valid {
    if (self.owner && [self.owner isEqual:DKFlameRuntime.shared.account]) return YES;
    self.friends = self.filtered = @[];
    [self.chosen removeAllObjects];
    self.records = nil;
    self.controlEnabled = NO;
    self.text = @"";
    self.enabled.on = NO;
    self.navigationItem.rightBarButtonItem.enabled = NO;
    self.enabled.enabled = NO;
    self.hint = @"当前账号无法确认。请进入消息页后重新打开。";
    [self updateList];
    return NO;
}

- (void)statusChanged:(NSNotification *)notification {
    if (![self valid]) return;
    if (self.friends.count) self.hint = DKFlameRuntime.shared.notice;
    self.records = [DKFlameRuntime.shared todayRecordsFor:self.owner];
    [self updateList];
}

- (void)refresh {
    if (![self valid]) return;
    self.records = [DKFlameRuntime.shared todayRecordsFor:self.owner];
    self.friends = [DKFlameRuntime.shared friendsFor:self.owner];
    if (!self.friends) self.hint = @"暂时无法读取互关好友，请进入消息页后刷新。";
    else if (!self.friends.count) self.hint = @"未找到可选的互关好友，请先进入消息页后刷新。";
    else {
        self.hint = DKFlameRuntime.shared.notice;
        [self.chosen intersectSet:[NSSet setWithArray:[self.friends valueForKey:@"id"]]];
    }
    [self updateList];
}

- (void)changePage {
    [self.view endEditing:YES];
    BOOL settings = self.page.selectedSegmentIndex == 1;
    self.tableView.tableHeaderView = settings ? nil : self.listHeader;
    [self.navigationController setToolbarHidden:settings animated:NO];
    [self filterChanged];
}

- (void)updateList {
    NSInteger scope = self.filter.selectedSegmentIndex;
    NSString *query = [self.search.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    self.filtered = [self.friends filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *row, NSDictionary *bindings) {
        if (scope == 1 && ![self.chosen containsObject:row[@"id"]]) return NO;
        if (scope == 2 && ![row[@"confirmed"] boolValue]) return NO;
        return !query.length || [row[@"name"] localizedCaseInsensitiveContainsString:query] ||
               [row[@"remark"] localizedCaseInsensitiveContainsString:query];
    }]];
    [self.filter setTitle:[NSString stringWithFormat:@"全部 %lu", (unsigned long)self.friends.count] forSegmentAtIndex:0];
    [self.filter setTitle:[NSString stringWithFormat:@"已选 %lu", (unsigned long)self.chosen.count] forSegmentAtIndex:1];
    self.send.title = [NSString stringWithFormat:@"立即续火花 (%lu)", (unsigned long)self.chosen.count];
    self.send.enabled = self.chosen.count && self.friends.count && !DKFlameRuntime.shared.busy;
    self.batch.enabled = self.friends.count > 0;
    self.reload.enabled = self.navigationItem.rightBarButtonItem.enabled;
    [self.tableView reloadData];
}

- (void)filterChanged {
    [self updateList];
    [self.tableView setContentOffset:CGPointMake(0, -self.tableView.adjustedContentInset.top) animated:NO];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)text { [self filterChanged]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar { [searchBar resignFirstResponder]; }

- (void)selectConfirmed {
    if (![self valid]) return;
    BOOL found = NO;
    for (NSDictionary *row in self.filtered) {
        if (![row[@"confirmed"] boolValue]) continue;
        [self.chosen addObject:row[@"id"]];
        found = YES;
    }
    if (!found) [self message:@"列表中没有已确认的火花好友。状态待核对的好友请逐个勾选。"];
    [self updateList];
}

- (void)clearSelection {
    if (![self valid]) return;
    [self.chosen removeAllObjects];
    [self updateList];
}

- (void)sendNow { [self confirm:YES control:NO]; }
- (void)save { [self confirm:NO control:NO]; }

- (void)copyControl {
    NSString *link = [DKFlameRuntime.shared createControlLinkFor:self.owner];
    if (!link) { [self message:@"无法生成链接，请检查当前安装包是否保留抖音 URL 方案和已保存的好友。"]; return; }
    self.controlEnabled = YES;
    [self.tableView reloadData];
    [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":link}]
        options:@{UIPasteboardOptionLocalOnly:@YES, UIPasteboardOptionExpirationDate:[NSDate dateWithTimeIntervalSinceNow:300]}];
    [self message:@"专属链接已复制，5 分钟内可粘贴，请勿分享。\n\n1. 在「快捷指令」新建「续火花」，添加「打开 URL」并粘贴链接。\n2. 在控制中心添加「快捷指令」控件，选择「续火花」。\n3. 点一下控件即可打开抖音，按已保存的名单和文字执行。\n\n首次使用前请正常发送一条文字私信。更改名单或文字后需要重新复制链接。"];
}

- (void)confirm:(BOOL)manual control:(BOOL)control {
    [self.view endEditing:YES];
    if (![self valid]) return;
    if (DKFlameRuntime.shared.busy && (manual || control || self.enabled.on)) { [self message:@"有一条消息正在等待回执。"]; return; }
    NSString *text = [self.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ((manual || control || self.enabled.on) && (!self.friends.count || !self.chosen.count || !text.length)) {
        [self message:@"请选择已有火花的互关好友并填写发送文字。"]; return;
    }
    NSMutableArray *ids = [NSMutableArray array], *names = [NSMutableArray array], *unknown = [NSMutableArray array];
    for (NSDictionary *row in self.friends) {
        if (![self.chosen containsObject:row[@"id"]]) continue;
        [ids addObject:row[@"id"]];
        NSString *name = [row[@"remark"] length] ? [NSString stringWithFormat:@"%@（%@）", row[@"remark"], row[@"name"]] : row[@"name"];
        if (![row[@"confirmed"] boolValue]) {
            [unknown addObject:row[@"id"]];
            name = [name stringByAppendingString:@"（火花待核对）"];
        }
        [names addObject:name];
    }
    NSDateComponents *c = [NSCalendar.currentCalendar components:NSCalendarUnitHour | NSCalendarUnitMinute fromDate:self.time.date];
    NSArray *peers = self.friends.count ? [ids copy] : self.chosen.allObjects;
    NSArray *approved = self.friends.count ? unknown : [DKFlameRuntime.shared settingsFor:self.owner][@"approvedUnknown"];
    NSDictionary *state = @{@"peers":peers, @"approvedUnknown":approved ?: @[], @"enabled":@(self.enabled.on), @"minute":@(c.hour * 60 + c.minute),
                            @"text":text.length ? text : @"🔥"};
    void (^commit)(void) = ^{
        if (![self valid]) return;
        if (![DKFlameRuntime.shared save:state account:self.owner]) {
            [self message:@"无法安全保存设置，本次未执行。"]; return;
        }
        self.controlEnabled = [DKFlameRuntime.shared settingsFor:self.owner][@"controlKey"] != nil;
        if (control) [self copyControl];
        else if (manual) [DKFlameRuntime.shared start:peers account:self.owner text:text manual:YES];
        else [self close];
    };
    if (!manual && !control && !self.enabled.on && !unknown.count) { commit(); return; }
    NSString *when = self.enabled.on ? [NSString stringWithFormat:@"每天 %02ld:%02ld，已过时间则前台补执行。", (long)c.hour, (long)c.minute] : @"定时发送保持关闭。";
    NSString *details = [NSString stringWithFormat:@"%@\n已选 %lu 人，触发后无论最后一条消息是谁发送都会执行续火花。\n%@\n\n发送文字\n%@", when, (unsigned long)peers.count, [names componentsJoinedByString:@"、"], text];
    if (unknown.count) details = [details stringByAppendingString:@"\n\n请核对标记为待核对的好友。确认后也会向他们发送续火花私信。"];
    if (control) details = [details stringByAppendingString:@"\n\n专属链接可以触发这份名单的发送，请勿分享。"];
    NSString *title = control ? @"保存并复制控制中心链接？" : manual ? @"保存设置并立即续火花？" : self.enabled.on ? @"启用定时发送？" : @"保存所选好友？";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:details preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:control ? @"保存并复制" : manual ? @"确认发送" : @"确认保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) { commit(); }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.page.selectedSegmentIndex == 1 ? 2 : 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (self.page.selectedSegmentIndex == 0) return self.filtered.count;
    return section == 0 ? 3 : (self.controlEnabled ? 2 : 1);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (self.page.selectedSegmentIndex == 1) return section == 0 ? @"定时与内容" : @"控制中心";
    if (!self.friends.count) return self.hint;
    if (!self.filtered.count) {
        if (self.search.text.length) return @"没有匹配的好友";
        return self.filter.selectedSegmentIndex == 1 ? @"还没有选择好友" : @"暂无已确认的火花好友";
    }
    if (self.hint.length) return self.hint;
    if (!self.enabled.on) return @"定时已关 · 可手动续火花";
    NSDateComponents *c = [NSCalendar.currentCalendar components:NSCalendarUnitHour | NSCalendarUnitMinute fromDate:self.time.date];
    return [NSString stringWithFormat:@"每天 %02ld:%02ld · 抖音在前台时执行", (long)c.hour, (long)c.minute];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (self.page.selectedSegmentIndex == 0) {
        return self.friends.count ? @"待核对的好友请确认已有火花和单聊后逐个勾选。已发送仅代表收到私信回执。" : nil;
    }
    return section == 0 ? @"保存后生效。仅在抖音前台执行，错过时间会在当天补发。无论最后一条消息是谁发的，都会按设置发送。"
                        : @"通过快捷指令向已保存的好友续火花。更改名单或文字后，请重新复制链接。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)p {
    if (self.page.selectedSegmentIndex == 1) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
        cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        if (p.section == 0) {
            cell.textLabel.text = @[@"自动续火花", @"每日发送时间", @"发送文字"][p.row];
            cell.imageView.image = [UIImage systemImageNamed:@[@"flame.fill", @"clock", @"text.bubble"][p.row]];
            cell.imageView.tintColor = UIColor.systemOrangeColor;
            if (p.row == 0) cell.accessoryView = self.enabled;
            else if (p.row == 1) cell.accessoryView = self.time;
            else {
                cell.detailTextLabel.text = self.text;
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            }
            if (p.row != 2) cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            cell.textLabel.text = p.row ? @"停用控制中心链接" : self.controlEnabled ? @"复制控制中心链接" : @"添加到控制中心";
            cell.textLabel.textColor = p.row ? UIColor.systemRedColor : self.view.tintColor;
            cell.imageView.image = [UIImage systemImageNamed:p.row ? @"minus.circle" : @"link"];
            cell.imageView.tintColor = cell.textLabel.textColor;
            cell.accessibilityTraits = UIAccessibilityTraitButton;
        }
        return cell;
    }
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"friend"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"friend"];
    NSDictionary *row = self.filtered[p.row];
    cell.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    cell.textLabel.textColor = UIColor.labelColor;
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.textLabel.text = [row[@"remark"] length] ? [NSString stringWithFormat:@"%@ · %@", row[@"remark"], row[@"name"]] : row[@"name"];
    NSString *days = [row[@"days"] integerValue] ? [NSString stringWithFormat:@"🔥 %@ 天", row[@"days"]] : @"已有火花";
    BOOL selected = [self.chosen containsObject:row[@"id"]];
    NSString *status = self.records[row[@"id"]] ?: (selected ? @"待发送" : nil);
    NSString *detail = [row[@"confirmed"] boolValue] ? days : @"火花待核对";
    cell.detailTextLabel.text = status.length ? [NSString stringWithFormat:@"%@ · %@", detail, status] : detail;
    UIImageView *check = (UIImageView *)cell.accessoryView;
    if (!check) {
        check = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 24, 24)];
        check.contentMode = UIViewContentModeScaleAspectFit;
        cell.accessoryView = check;
    }
    check.image = [UIImage systemImageNamed:selected ? @"checkmark.circle.fill" : @"circle"];
    check.tintColor = selected ? UIColor.systemOrangeColor : UIColor.tertiaryLabelColor;
    cell.accessibilityTraits = UIAccessibilityTraitButton | (selected ? UIAccessibilityTraitSelected : 0);
    DKInsCancelHostImageRequestOnView(cell.imageView);
    cell.imageView.image = [UIImage systemImageNamed:@"person.crop.circle"];
    cell.imageView.contentMode = UIViewContentModeScaleAspectFill;
    cell.imageView.clipsToBounds = YES;
    cell.imageView.layer.cornerRadius = 18.;
    cell.imageView.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:33.];
    if ([row[@"avatar"] length]) {
        __weak UITableViewCell *weakCell = cell;
        __weak typeof(self) weakSelf = self;
        DKInsLoadAvatarViaHostWebImage(cell.imageView, @[row[@"avatar"]], ^(UIImage *img) {
            DKFlamePanel *panel = weakSelf;
            NSIndexPath *index = [panel.tableView indexPathForCell:weakCell];
            if (!img || !index || panel.page.selectedSegmentIndex != 0 || index.row >= panel.filtered.count || panel.filtered[index.row] != row) return;
            UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(36, 36)];
            weakCell.imageView.image = [r imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
                [img drawInRect:CGRectMake(0,0,36,36)];
            }];
            [weakCell setNeedsLayout];
        });
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)p {
    [tableView deselectRowAtIndexPath:p animated:YES];
    if (![self valid]) return;
    if (self.page.selectedSegmentIndex == 0) {
        NSString *uid = self.filtered[p.row][@"id"];
        if ([self.chosen containsObject:uid]) [self.chosen removeObject:uid]; else [self.chosen addObject:uid];
        [self updateList];
    } else if (p.section == 1) {
        if (p.row == 0) { [self confirm:NO control:YES]; return; }
        if (![DKFlameRuntime.shared revokeControlFor:self.owner]) { [self message:@"未能停用链接。"]; return; }
        self.controlEnabled = NO;
        self.hint = @"已停用控制中心链接。";
        [tableView reloadData];
    } else if (p.row == 2) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"续火花文字" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.text = self.text; }];
        [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        __weak UIAlertController *weakAlert = a;
        [a addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            self.text = weakAlert.textFields.firstObject.text;
            [self.tableView reloadData];
        }]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
}
@end

__attribute__((constructor)) static void DKRegisterFlames(void) {
    DKSettingsRegister(DKKeyFlameSettings, ^AWESettingItemModel *{
        AWESettingItemModel *row = DKMakeAction(DKKeyFlameSettings, @"自动续火花", @"选择好友、立即续火花和定时发送",
            ^(__unused AWESettingItemModel *item, UIViewController *presenter) {
                DKFlamePanel *panel = [[DKFlamePanel alloc] initWithStyle:UITableViewStyleInsetGrouped];
                UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:panel];
                panel.anchor = presenter;
                DKSettingsApplyAppearance(nav, presenter);
                DKSettingsApplyAppearance(panel, presenter);
                [presenter presentViewController:nav animated:YES completion:nil];
            });
        return DKSettingsWithoutBackup(row);
    });
}
