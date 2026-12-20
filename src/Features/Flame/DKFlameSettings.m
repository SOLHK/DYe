#import "DKFlameRuntime.h"
#import "DKInstagramAuthorView.h"
#import "DKSettings.h"
#import "DKKeys.h"

@interface DKFlamePanel : UITableViewController <UISearchBarDelegate>
@property(nonatomic, copy) NSString *owner, *text;
@property(nonatomic, strong) NSMutableSet *chosen;
@property(nonatomic, copy) NSArray<NSDictionary *> *friends, *filtered;
@property(nonatomic, strong) UISearchBar *search;
@property(nonatomic, strong) UISwitch *enabled;
@property(nonatomic, strong) UIDatePicker *time;
@property(nonatomic, copy) NSString *hint;
@end

@implementation DKFlamePanel
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"自动续火花";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave target:self action:@selector(save)];
    self.search = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 54)];
    self.search.placeholder = @"搜索昵称或备注";
    self.search.delegate = self;
    self.tableView.tableHeaderView = self.search;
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
    self.enabled.on = [state[@"enabled"] boolValue];
    self.text = state[@"text"] ?: @"🔥";
    NSInteger m = [state[@"minute"] integerValue];
    self.time.date = [NSCalendar.currentCalendar dateBySettingHour:m/60 minute:m%60 second:0 ofDate:NSDate.date options:0] ?: NSDate.date;
    self.chosen = [NSMutableSet setWithArray:state[@"peers"] ?: @[]];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(statusChanged:) name:@"DYeFlameStatusChanged" object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(statusChanged:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [self refresh];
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
    self.text = @"";
    self.enabled.on = NO;
    self.navigationItem.rightBarButtonItem.enabled = NO;
    self.enabled.enabled = NO;
    self.hint = @"当前账号无法确认。请进入消息页后重新打开。";
    [self.tableView reloadData];
    return NO;
}

- (void)statusChanged:(NSNotification *)notification {
    if (![self valid]) return;
    self.hint = DKFlameRuntime.shared.notice;
    [self.tableView reloadData];
}

- (void)refresh {
    if (![self valid]) return;
    self.friends = [DKFlameRuntime.shared friendsFor:self.owner];
    if (!self.friends) self.hint = @"暂时无法读取互关好友，请进入消息页后刷新。";
    else if (!self.friends.count) self.hint = @"没有读到可确认的火花好友。";
    else {
        self.hint = DKFlameRuntime.shared.notice;
        [self.chosen intersectSet:[NSSet setWithArray:[self.friends valueForKey:@"id"]]];
    }
    [self searchBar:self.search textDidChange:self.search.text];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)text {
    self.filtered = !text.length ? self.friends : [self.friends filteredArrayUsingPredicate:
        [NSPredicate predicateWithBlock:^BOOL(NSDictionary *row, NSDictionary *bindings) {
            return [row[@"name"] localizedCaseInsensitiveContainsString:text] ||
                   [row[@"remark"] localizedCaseInsensitiveContainsString:text];
        }]];
    [self.tableView reloadData];
}

- (void)save { [self confirm:NO]; }

- (void)confirm:(BOOL)manual {
    [self.view endEditing:YES];
    if (![self valid]) return;
    if (DKFlameRuntime.shared.busy && (manual || self.enabled.on)) { [self message:@"有一条消息正在等待回执。"]; return; }
    NSString *text = [self.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ((manual || self.enabled.on) && (!self.friends.count || !self.chosen.count || !text.length)) {
        [self message:@"请选择已有火花的互关好友并填写发送文字。"]; return;
    }
    NSMutableArray *ids = [NSMutableArray array], *names = [NSMutableArray array];
    for (NSDictionary *row in self.friends) {
        if (![self.chosen containsObject:row[@"id"]]) continue;
        [ids addObject:row[@"id"]];
        NSString *name = [row[@"remark"] length] ? [NSString stringWithFormat:@"%@（%@）", row[@"remark"], row[@"name"]] : row[@"name"];
        [names addObject:name];
    }
    NSDateComponents *c = [NSCalendar.currentCalendar components:NSCalendarUnitHour | NSCalendarUnitMinute fromDate:self.time.date];
    NSArray *peers = self.friends.count ? [ids copy] : self.chosen.allObjects;
    NSDictionary *state = @{@"peers":peers, @"enabled":@(self.enabled.on), @"minute":@(c.hour * 60 + c.minute),
                            @"text":text.length ? text : @"🔥"};
    void (^commit)(void) = ^{
        if (![self valid]) return;
        if (![DKFlameRuntime.shared save:state account:self.owner]) {
            [self message:@"无法安全保存设置，本次未执行。"]; return;
        }
        if (manual) [DKFlameRuntime.shared start:peers account:self.owner text:text manual:YES];
        else [self close];
    };
    if (!manual && !self.enabled.on) { commit(); return; }
    NSString *when = self.enabled.on ? [NSString stringWithFormat:@"每天 %02ld:%02ld，已过时间则前台补执行。", (long)c.hour, (long)c.minute] : @"定时发送保持关闭。";
    NSString *details = [NSString stringWithFormat:@"%@\n已选 %lu 人，今日已互动或已有记录的好友将跳过。\n%@\n\n发送文字\n%@", when, (unsigned long)peers.count, [names componentsJoinedByString:@"、"], text];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:manual ? @"保存设置并立即续火花？" : @"启用定时发送？" message:details preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:manual ? @"确认发送" : @"确认启用" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) { commit(); }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 4 : section == 1 ? 3 : self.filtered.count;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"发送设置";
    if (section == 1) return [NSString stringWithFormat:@"已选 %lu 人", (unsigned long)self.chosen.count];
    return [NSString stringWithFormat:@"火花好友 · %lu", (unsigned long)self.filtered.count];
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"保存后生效。首次保存后，需通过一次正常文字私信确认格式。仅在抖音前台执行，每人每天最多一次。待确认和失败均不自动重试。已发送表示收到私信回执，火花状态以抖音为准。";
    return section == 1 ? self.hint : nil;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)p {
    if (p.section < 2) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.textLabel.text = p.section == 0 ? @[@"自动续火花", @"续火花文字", @"每日发送时间", @"立即续火花"][p.row]
            : @[@"刷新好友列表", @"全选当前列表", @"取消全选"][p.row];
        if (p.section == 0 && p.row == 0) cell.accessoryView = self.enabled;
        else if (p.section == 0 && p.row == 2) cell.accessoryView = self.time;
        else if (p.section == 0 && p.row == 1) {
            cell.detailTextLabel.text = self.text;
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else cell.textLabel.textColor = self.view.tintColor;
        return cell;
    }
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"friend"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"friend"];
    NSDictionary *row = self.filtered[p.row];
    cell.textLabel.text = [row[@"remark"] length] ? [NSString stringWithFormat:@"%@ · %@", row[@"remark"], row[@"name"]] : row[@"name"];
    NSString *days = [row[@"days"] integerValue] ? [NSString stringWithFormat:@"%@ 天", row[@"days"]] : @"天数未返回";
    NSString *status = [DKFlameRuntime.shared status:row[@"id"] account:self.owner];
    BOOL selected = [self.chosen containsObject:row[@"id"]];
    if (!selected && [status isEqual:@"待发送"]) status = @"未选择";
    cell.detailTextLabel.text = [NSString stringWithFormat:@"🔥 %@ · %@", days, status];
    cell.accessoryType = selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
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
            if (!img || !index || index.section != 2 || index.row >= panel.filtered.count || panel.filtered[index.row] != row) return;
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
    if (p.section == 2) {
        NSString *uid = self.filtered[p.row][@"id"];
        if ([self.chosen containsObject:uid]) [self.chosen removeObject:uid]; else [self.chosen addObject:uid];
    } else if (p.section == 1) {
        if (p.row == 0) { [self refresh]; return; }
        if (p.row == 1) [self.chosen addObjectsFromArray:[self.filtered valueForKey:@"id"]];
        else [self.chosen removeAllObjects];
    } else if (p.row == 3) {
        [self confirm:YES]; return;
    } else if (p.row == 1) {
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
    [tableView reloadData];
}
@end

__attribute__((constructor)) static void DKRegisterFlames(void) {
    DKSettingsRegister(DKKeyFlameSettings, ^AWESettingItemModel *{
        AWESettingItemModel *row = DKMakeAction(DKKeyFlameSettings, @"自动续火花", @"火花好友、发送文字与时间",
            ^(__unused AWESettingItemModel *item, UIViewController *presenter) {
                DKFlamePanel *panel = [[DKFlamePanel alloc] initWithStyle:UITableViewStyleInsetGrouped];
                UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:panel];
                [presenter presentViewController:nav animated:YES completion:nil];
            });
        return DKSettingsWithoutBackup(row);
    });
}
