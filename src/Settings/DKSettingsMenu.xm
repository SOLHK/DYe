//
//  DKSettingsMenu.xm
//  在「抖音设置」主页插入 Dye 入口，并按 DKSettingsLayout 建出各级设置页。
//  页面统一走 DKMakeSettingsPage：卡片样式、viewModel 挂在关联对象上、出现时接管弹窗宿主并重算联动锁。
//

#import "DKSettingsInternal.h"
#import "DKSettingsLayout.h"
#import "DKInstagramSystemThemeSync.h"
#import "DKKeys.h"
#import "DKSearchOverlay.h"
#import "DKSearchReveal.h"
#import "DKSmartClean.h"
#import "DKUtils.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

static char kDKViewModelKey;   // 手动创建的设置页把 viewModel 挂在这，有值即 DYKiller 页面
static char kDKOwnedSectionsKey; // 锁定本插件设置页的分区数组，防止宿主 AWESettingsViewModel 异步刷新覆盖为官方设置
static char kDKPageNoteKey;    // 页面顶部说明文字
static char kDKPageNoteViewKey; // 承载顶部说明的表头视图
static char kDKOpenMainPendingKey;
static char kDKHeroHeaderKey;   // 一级页使用按页面排列的表头
static char kDKHeroViewKey;

// 顶部说明的排版：左右缩进与抖音分区页脚文字一致（卡片外边距 16 + 文字缩进 16）。
static const CGFloat kDKNoteInset = 32.0;
static const CGFloat kDKNoteTop = 12.0;
static const CGFloat kDKNoteBottom = 4.0;

static NSString *const kDKUnplacedHeader = @"未归类";
static NSString *const kDKEmptyPlaceholder = @"暂无设置项";

#pragma mark - 注册表

static NSMutableDictionary<NSString *, DKSettingItemBuilder> *DKBuilderRegistry(void) {
    static NSMutableDictionary *registry;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ registry = [NSMutableDictionary dictionary]; });
    return registry;
}

void DKSettingsRegister(NSString *key, DKSettingItemBuilder builder) {
    if (!key.length || !builder) return;
    NSMutableDictionary *registry = DKBuilderRegistry();
    if (registry[key]) {
        NSLog(@"[Dye] 设置键重复登记，保留首个：%@", key);
        return;
    }
    registry[key] = [builder copy];
}

AWESettingItemModel *DKSettingsBuildItem(NSString *key) {
    if (!key) return nil;
    DKSettingItemBuilder builder = DKBuilderRegistry()[key];
    return builder ? builder() : nil;
}

NSArray<NSString *> *DKSettingsRegisteredKeys(void) {
    NSDictionary *registry = DKBuilderRegistry();
    NSMutableArray<NSString *> *keys = [NSMutableArray arrayWithCapacity:registry.count];
    for (NSString *key in DKSettingsLayoutOrderedKeys()) {
        if (registry[key]) [keys addObject:key];
    }
    NSSet<NSString *> *placed = DKSettingsLayoutKeys();
    for (NSString *key in [registry.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        if (![placed containsObject:key]) [keys addObject:key];
    }
    return keys;
}

#pragma mark - 当前页

// 当前显示的 DYKiller 设置页；子页出现时由 viewWillAppear 接管。
static __weak AWESettingBaseViewController *gSettingsPresenter = nil;

UIViewController *DKSettingsCurrentPage(void) {
    return gSettingsPresenter;
}

static UIUserInterfaceStyle DKSettingsStyleFromColor(UIColor *color, UITraitCollection *traits) {
    if (!color) return UIUserInterfaceStyleUnspecified;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    if (CGColorGetAlpha(resolved.CGColor) < 0.5) return UIUserInterfaceStyleUnspecified;
    return DKGlassColorIsInk(resolved) ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
}

static UIUserInterfaceStyle DKSettingsStyleFromController(UIViewController *controller) {
    if (!controller) return UIUserInterfaceStyleUnspecified;
    UITableView *table = DKSettingsPageTableView(controller);
    UIUserInterfaceStyle style = DKSettingsStyleFromColor(table.backgroundColor, table.traitCollection);
    if (style != UIUserInterfaceStyleUnspecified) return style;
    UIView *view = controller.viewIfLoaded;
    style = DKSettingsStyleFromColor(view.backgroundColor, view.traitCollection);
    if (style != UIUserInterfaceStyleUnspecified) return style;
    for (UIView *sub in view.subviews) {
        if (![sub isKindOfClass:%c(AWENavigationBar)]) continue;
        AWENavigationBar *bar = (AWENavigationBar *)sub;
        style = DKSettingsStyleFromColor(bar.backgroundColor, bar.traitCollection);
        if (style != UIUserInterfaceStyleUnspecified) return style;
        UILabel *title = [bar respondsToSelector:@selector(titleLabel)] ? bar.titleLabel : nil;
        if (title.textColor) {
            UIColor *resolved = [title.textColor resolvedColorWithTraitCollection:title.traitCollection];
            if (CGColorGetAlpha(resolved.CGColor) >= 0.5) {
                return DKGlassColorIsInk(resolved) ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
            }
        }
        break;
    }
    return UIUserInterfaceStyleUnspecified;
}

UIUserInterfaceStyle DKSettingsEffectiveInterfaceStyle(UIView *anchor) {
    if (!DKAppearanceFollowsDouyin()) {
        return DKPluginInterfaceStyle(anchor ?: gSettingsPresenter.viewIfLoaded);
    }
    for (UIView *view = anchor; view; view = view.superview) {
        if ([view isKindOfClass:UITableView.class]) {
            UIUserInterfaceStyle style = DKSettingsStyleFromColor(view.backgroundColor, view.traitCollection);
            if (style != UIUserInterfaceStyleUnspecified) return style;
        }
        UIResponder *next = view.nextResponder;
        if ([next isKindOfClass:%c(AWESettingBaseViewController)]) {
            UIUserInterfaceStyle style = DKSettingsStyleFromController((UIViewController *)next);
            if (style != UIUserInterfaceStyleUnspecified) return style;
        }
    }
    UIUserInterfaceStyle style = DKSettingsStyleFromController(gSettingsPresenter);
    if (style != UIUserInterfaceStyleUnspecified) return style;
    return DKPluginInterfaceStyle(anchor ?: gSettingsPresenter.viewIfLoaded);
}

void DKSettingsApplyAppearance(UIViewController *controller, UIViewController *presenter) {
    if (!controller) return;
    UIView *anchor = presenter.viewIfLoaded ?: gSettingsPresenter.viewIfLoaded;
    UIUserInterfaceStyle style = DKSettingsEffectiveInterfaceStyle(anchor);
    if (style != UIUserInterfaceStyleUnspecified) {
        controller.overrideUserInterfaceStyle = style;
    }
}

static AWESettingsViewModel *DKPageViewModel(UIViewController *page) {
    return page ? objc_getAssociatedObject(page, &kDKViewModelKey) : nil;
}

UITableView *DKSettingsPageTableView(UIViewController *page) {
    if (![page respondsToSelector:@selector(tableView)]) return nil;
    UITableView *table = ((AWESettingBaseViewController *)page).tableView;
    return [table isKindOfClass:UITableView.class] ? table : nil;
}

AWESettingItemModel *DKSettingsFindItem(UIViewController *page, NSString *identifier) {
    for (AWESettingSectionModel *section in DKPageViewModel(page).sectionDataArray) {
        for (AWESettingItemModel *item in section.itemArray) {
            if ([item.identifier isEqualToString:identifier]) return item;
        }
    }
    return nil;
}

void DKSettingsEnumerateItems(UIViewController *page, void (^block)(AWESettingItemModel *item)) {
    if (!block) return;
    for (AWESettingSectionModel *section in DKPageViewModel(page).sectionDataArray) {
        for (AWESettingItemModel *item in section.itemArray) block(item);
    }
}

void DKSettingsReloadCurrentPage(void) {
    UIViewController *page = gSettingsPresenter;
    DKSettingsApplyLocks(DKPageViewModel(page).sectionDataArray);
    [DKSettingsPageTableView(page) reloadData];
}

NSArray *DKSettingsPageSections(UIViewController *page) {
    return DKPageViewModel(page).sectionDataArray;
}

void DKSettingsValuesChanged(void) {
    UIViewController *page = gSettingsPresenter;
    NSArray<AWESettingItemModel *> *changed = DKSettingsApplyLocks(DKPageViewModel(page).sectionDataArray);
    for (AWESettingItemModel *item in changed) {
        if ([item respondsToSelector:@selector(refreshCell)]) [item refreshCell];
        else { [DKSettingsPageTableView(page) reloadData]; break; }
    }
}

#pragma mark - 建页

AWESettingSectionModel *DKSettingsMakeSection(NSString *header, NSString *footer, NSArray<AWESettingItemModel *> *items) {
    AWESettingSectionModel *section = [[%c(AWESettingSectionModel) alloc] init];
    section.sectionHeaderTitle = header;
    section.sectionHeaderHeight = 40;
    section.type = 0;
    section.itemArray = items;
    if (footer.length && [section respondsToSelector:@selector(setSectionFooterTitle:)]) {
        section.sectionFooterTitle = footer;
        if ([section respondsToSelector:@selector(setUseNewFooterLayout:)]) section.useNewFooterLayout = YES;
    }
    return section;
}

static void DKSetNavigationTitle(UIViewController *page, NSString *title) {
    for (UIView *sub in page.view.subviews) {
        if (![sub isKindOfClass:%c(AWENavigationBar)]) continue;
        AWENavigationBar *bar = (AWENavigationBar *)sub;
        if ([bar respondsToSelector:@selector(titleLabel)]) bar.titleLabel.text = title;
        return;
    }
}

static void DKShowEmptyPlaceholder(UIViewController *page) {
    UITableView *table = DKSettingsPageTableView(page);
    if (!table) return;
    UILabel *label = [[UILabel alloc] init];
    label.text = kDKEmptyPlaceholder;
    label.textAlignment = NSTextAlignmentCenter;
    label.font = [UIFont systemFontOfSize:13.0];
    label.textColor = UIColor.secondaryLabelColor;
    label.overrideUserInterfaceStyle = DKSettingsEffectiveInterfaceStyle(table);
    table.backgroundView = label;
}

// 手动建一个设置页：卡片样式要在 viewDidLoad 前设好（抖音在那里按 useCardUIStyle 配样式）。
static AWESettingBaseViewController *DKMakeSettingsPage(NSString *title, NSArray *sections) {
    AWESettingBaseViewController *page = [[%c(AWESettingBaseViewController) alloc] init];
    if ([page respondsToSelector:@selector(setUseCardUIStyle:)]) page.useCardUIStyle = YES;
    if ([page respondsToSelector:@selector(setColorStyle:)]) page.colorStyle = 2;

    // 优先实例化无业务观察者的基类 AWESettingBaseViewModel，并用 kDKOwnedSectionsKey 永久锁定分区，
    // 彻底杜绝 AWESettingsViewModel 收到宿主用户/配置异步通知后重建官方设置分区，造成「上半插件卡片、下半官方设置」串页。
    Class baseVMCls = %c(AWESettingBaseViewModel);
    Class vmCls = (baseVMCls
                   && [baseVMCls instancesRespondToSelector:@selector(sectionDataArray)]
                   && [baseVMCls instancesRespondToSelector:@selector(setSectionDataArray:)])
        ? baseVMCls : %c(AWESettingsViewModel);
    AWESettingsViewModel *viewModel = [[vmCls alloc] init];
    if ([viewModel respondsToSelector:@selector(setColorStyle:)]) viewModel.colorStyle = 2;
    NSArray *ownedSections = [sections copy] ?: @[];
    if ([viewModel respondsToSelector:@selector(setSectionDataArray:)]) {
        viewModel.sectionDataArray = ownedSections;
    }
    objc_setAssociatedObject(viewModel, &kDKOwnedSectionsKey, ownedSections, OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(page, &kDKViewModelKey, viewModel, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKSettingsApplyLocks(ownedSections);

    BOOL empty = ownedSections.count == 0;
    dispatch_async(dispatch_get_main_queue(), ^{
        DKSetNavigationTitle(page, title);
        if (empty) DKShowEmptyPlaceholder(page);
    });
    return page;
}

// 顶部说明文字：字体与颜色取抖音分区页脚的说明文字，取不到时用 13pt 次要文字色；行数不限。
static UILabel *DKMakeNoteLabel(NSString *note) {
    UILabel *label = [[UILabel alloc] init];
    label.numberOfLines = 0;
    label.font = [UIFont systemFontOfSize:13.0];
    label.textColor = UIColor.secondaryLabelColor;
    Class footerClass = NSClassFromString(@"AWESettingsTableSectionFooterView");
    if ([footerClass instancesRespondToSelector:@selector(footerNoticeLabel)]) {
        AWESettingsTableSectionFooterView *footer = [[footerClass alloc] initWithReuseIdentifier:nil];
        UILabel *sample = footer.footerNoticeLabel;
        if ([sample isKindOfClass:UILabel.class]) {
            if (sample.font) label.font = sample.font;
            if (sample.textColor) label.textColor = sample.textColor;
        }
    }
    label.text = note;
    return label;
}

// 顶部说明放在表头视图里，按表格宽度算出完整高度；宽度或高度变了才重设表头。
static void DKLayoutPageNote(UIViewController *page) {
    NSString *note = objc_getAssociatedObject(page, &kDKPageNoteKey);
    UITableView *table = note.length ? DKSettingsPageTableView(page) : nil;
    CGFloat width = CGRectGetWidth(table.bounds);
    if (!table || width <= kDKNoteInset * 2.0) return;
    UIView *header = objc_getAssociatedObject(page, &kDKPageNoteViewKey);
    if (!header) {
        header = [[UIView alloc] initWithFrame:CGRectZero];
        [header addSubview:DKMakeNoteLabel(note)];
        objc_setAssociatedObject(page, &kDKPageNoteViewKey, header, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIUserInterfaceStyle style = DKSettingsEffectiveInterfaceStyle(table);
    if (header.overrideUserInterfaceStyle != style) header.overrideUserInterfaceStyle = style;
    UILabel *label = header.subviews.firstObject;
    CGFloat textWidth = width - kDKNoteInset * 2.0;
    CGFloat textHeight = ceil([label sizeThatFits:CGSizeMake(textWidth, CGFLOAT_MAX)].height);
    CGRect frame = CGRectMake(0.0, 0.0, width, kDKNoteTop + textHeight + kDKNoteBottom);
    if (table.tableHeaderView == header && CGRectEqualToRect(header.frame, frame)) return;
    label.frame = CGRectMake(kDKNoteInset, kDKNoteTop, textWidth, textHeight);
    header.frame = frame;
    table.tableHeaderView = header;
}

#pragma mark - 一级页

static AWESettingItemModel *DKMakePageEntry(DKSettingsPage *spec);

static UIView *DKMakeHeroHeader(UIViewController *page) {
    UIView *header = [[UIView alloc] init];
    __weak UIViewController *weakPage = page;
    UIButton *version = [UIButton buttonWithType:UIButtonTypeCustom];
    [version setImage:DKSettingsStarIcon() forState:UIControlStateNormal];
    version.accessibilityLabel = [NSString stringWithFormat:@"Dye %@，查看更新", DKVersionDisplayText()];
    [version addAction:[UIAction actionWithHandler:^(__unused UIAction *action) {
        if (weakPage.viewIfLoaded) DKSettingsShowVersionCard(weakPage.view);
    }] forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:version];

    UIButton *search = [UIButton buttonWithType:UIButtonTypeSystem];
    search.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    search.layer.cornerRadius = 16;
    search.layer.cornerCurve = kCACornerCurveContinuous;
    search.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    search.contentEdgeInsets = UIEdgeInsetsMake(0, 16, 0, 12);
    [search setImage:[UIImage systemImageNamed:@"magnifyingglass"] forState:UIControlStateNormal];
    [search setTitle:@"  搜索设置" forState:UIControlStateNormal];
    search.tintColor = UIColor.secondaryLabelColor;
    search.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    [search addAction:[UIAction actionWithHandler:^(__unused UIAction *action) {
        DKSearchOpen(weakPage);
    }] forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:search];

    NSDictionary *details = @{
        @"播放页": @[@"play.rectangle.fill", @"暂停识图 · 画质 · 排版"],
        @"评论区": @[@"text.bubble.fill", @"输入框 · 玻璃 · 标签"],
        @"消息与聊天": @[@"paperplane.fill", @"消息列表 · 聊天顶栏"],
        @"搜索页": @[@"magnifyingglass", @"搜索框 · 历史 · 榜单"],
        @"好友页": @[@"person.2.fill", @"限时日常 · 私信面板"],
        @"个人主页": @[@"person.crop.circle", @"头像 · 作品 · 分页"],
    };
    UIColor *accent = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:0.70 green:0.71 blue:1 alpha:1]
            : [UIColor colorWithRed:0.32 green:0.30 blue:0.77 alpha:1];
    }];
    UIImageSymbolConfiguration *weight = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightMedium];
    for (DKSettingsPage *spec in DKSettingsLayoutMain().firstObject.rows) {
        NSArray<NSString *> *detail = details[spec.title];
        AWESettingItemModel *entry = DKMakePageEntry(spec);
        UIButton *card = [UIButton buttonWithType:UIButtonTypeSystem];
        card.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
        card.layer.cornerRadius = 19;
        card.layer.cornerCurve = kCACornerCurveContinuous;
        card.accessibilityLabel = spec.title;
        card.accessibilityValue = detail.lastObject;
        card.accessibilityIdentifier = spec.identifier;
        [card addAction:[UIAction actionWithHandler:^(__unused UIAction *action) {
            entry.cellTappedBlock();
        }] forControlEvents:UIControlEventTouchUpInside];

        UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:detail.firstObject withConfiguration:weight]];
        icon.contentMode = UIViewContentModeScaleAspectFit;
        icon.tintColor = accent;
        UILabel *title = [[UILabel alloc] init];
        title.text = spec.title;
        title.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledFontForFont:
                      [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold] maximumPointSize:23];
        title.textColor = UIColor.labelColor;
        UILabel *hint = [[UILabel alloc] init];
        hint.text = detail.lastObject;
        hint.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleFootnote] scaledFontForFont:
                     [UIFont systemFontOfSize:12.5 weight:UIFontWeightRegular] maximumPointSize:18];
        hint.textColor = UIColor.secondaryLabelColor;
        icon.tag = 1;
        title.tag = 2;
        hint.tag = 3;
        for (UILabel *label in @[title, hint]) {
            label.adjustsFontSizeToFitWidth = YES;
            label.minimumScaleFactor = 0.83;
        }
        [card addSubview:icon];
        [card addSubview:title];
        [card addSubview:hint];
        [header addSubview:card];
    }
    return header;
}

static void DKLayoutHeroHeader(UIViewController *page) {
    if (!objc_getAssociatedObject(page, &kDKHeroHeaderKey)) return;
    UITableView *table = DKSettingsPageTableView(page);
    CGFloat width = CGRectGetWidth(table.bounds);
    if (width < 120.0) return;
    UIView *header = objc_getAssociatedObject(page, &kDKHeroViewKey);
    if (!header) {
        header = DKMakeHeroHeader(page);
        objc_setAssociatedObject(page, &kDKHeroViewKey, header, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIUserInterfaceStyle style = DKSettingsEffectiveInterfaceStyle(table);
    if (header.overrideUserInterfaceStyle != style) header.overrideUserInterfaceStyle = style;
    BOOL large = UIContentSizeCategoryCompareToCategory(table.traitCollection.preferredContentSizeCategory,
                                                      UIContentSizeCategoryExtraExtraLarge) != NSOrderedAscending;
    NSUInteger columns = (large || width < 350) ? 1 : (width >= 620 ? 3 : 2);
    CGFloat gap = 10, inset = 16, top = 70, tileHeight = large ? 91 : 78;
    CGFloat tileWidth = floor((width - 2 * inset - gap * (columns - 1)) / columns);
    NSArray<UIView *> *controls = header.subviews;
    NSUInteger rows = (controls.count - 2 + columns - 1) / columns;
    CGRect frame = CGRectMake(0, 0, width, top + rows * (tileHeight + gap) - gap);
    if (table.tableHeaderView == header && CGRectEqualToRect(header.frame, frame)) return;
    controls[0].frame = CGRectMake(inset, 8, 48, 48);
    controls[1].frame = CGRectMake(inset + 48 + gap, 8, width - 2 * inset - 48 - gap, 48);
    for (NSUInteger i = 0; i < controls.count - 2; i++) {
        UIView *card = controls[i + 2];
        CGFloat x = inset + (i % columns) * (tileWidth + gap);
        CGFloat y = top + (i / columns) * (tileHeight + gap);
        card.frame = CGRectMake(x, y, tileWidth, tileHeight);
        [card viewWithTag:1].frame = CGRectMake(14, 15, 22, 21);
        [card viewWithTag:2].frame = CGRectMake(44, 10, tileWidth - 54, 31);
        [card viewWithTag:3].frame = CGRectMake(14, tileHeight - (large ? 39 : 33), tileWidth - 24, large ? 26 : 20);
    }
    header.frame = frame;
    table.tableHeaderView = header;
}

static void DKPushPage(UIViewController *presenter, AWESettingBaseViewController *page) {
    UINavigationController *nav = presenter.navigationController;
    if (nav && page) [nav pushViewController:page animated:YES];
}

static NSArray<AWESettingSectionModel *> *DKBuildSections(NSArray<DKSettingsSection *> *layout);

// 子页 / 动作入口；图标由 DKSettingsPrepareItem 统一挂上。
static AWESettingItemModel *DKMakeEntry(NSString *identifier, NSString *title) {
    AWESettingItemModel *item = [[%c(AWESettingItemModel) alloc] init];
    item.identifier = identifier;
    item.title = title;
    item.detail = @"";
    item.type = 0;
    item.cellType = 26;                // 可点击跳转型 cell
    item.isEnable = YES;
    return item;
}

static AWESettingItemModel *DKMakePageEntry(DKSettingsPage *spec) {
    AWESettingItemModel *item = DKMakeEntry(spec.identifier, spec.title);
    __weak AWESettingItemModel *weakItem = item;
    item.cellTappedBlock = ^{
        UIViewController *presenter = DKSettingsCurrentPage();
        if (!presenter || !weakItem.isEnable) return;
        AWESettingBaseViewController *page = DKSettingsBuildPage(spec);
        NSArray<NSString *> *parentPath = DKSearchPagePath(presenter);
        if (parentPath) DKSearchSetPagePath(page, [parentPath arrayByAddingObject:spec.identifier]);
        DKPushPage(presenter, page);
    };
    return item;
}

static AWESettingItemModel *DKMakeLinkEntry(DKSettingsLink *spec) {
    AWESettingItemModel *item = DKMakeEntry(spec.title, spec.title);
    if (spec.action == DKSettingsLinkVersion) {
        item.detail = DKVersionDisplayText();
    }
    item.cellTappedBlock = ^{
        UIViewController *presenter = DKSettingsCurrentPage();
        if (!presenter) return;
        switch (spec.action) {
            case DKSettingsLinkAuthor: DKSettingsShowAuthorCard(presenter.view); break;
            case DKSettingsLinkVersion: DKSettingsShowVersionCard(presenter.view); break;
        }
    };
    return item;
}

// 布局分区 → 抖音分区；未登记的键与空分区跳过。
static NSArray<AWESettingSectionModel *> *DKBuildSections(NSArray<DKSettingsSection *> *layout) {
    NSMutableArray<AWESettingSectionModel *> *sections = [NSMutableArray array];
    for (DKSettingsSection *spec in layout) {
        NSMutableArray<AWESettingItemModel *> *items = [NSMutableArray array];
        for (id row in spec.rows) {
            AWESettingItemModel *item = nil;
            NSString *icon = nil;
            if ([row isKindOfClass:DKSettingsRow.class]) {
                item = DKSettingsBuildItem(((DKSettingsRow *)row).key);
                icon = ((DKSettingsRow *)row).icon;
            } else if ([row isKindOfClass:DKSettingsPage.class]) {
                item = DKMakePageEntry(row);
                icon = ((DKSettingsPage *)row).icon;
            } else if ([row isKindOfClass:DKSettingsLink.class]) {
                item = DKMakeLinkEntry(row);
                icon = ((DKSettingsLink *)row).icon;
            }
            if (!item) continue;
            DKSettingsPrepareItem(item, icon);
            [items addObject:item];
        }
        if (items.count) [sections addObject:DKSettingsMakeSection(spec.header, spec.footer, items)];
    }
    return sections;
}

AWESettingBaseViewController *DKSettingsBuildPage(DKSettingsPage *spec) {
    if (!spec) return nil;
    AWESettingBaseViewController *page = DKMakeSettingsPage(spec.title, DKBuildSections(spec.sections));
    if (spec.note.length) objc_setAssociatedObject(page, &kDKPageNoteKey, spec.note, OBJC_ASSOCIATION_COPY_NONATOMIC);
    return page;
}

// 已登记却没写进布局表的键，放进一级页末尾，提醒补布局表。
static AWESettingSectionModel *DKBuildUnplacedSection(void) {
    NSSet<NSString *> *placed = DKSettingsLayoutKeys();
    NSArray<NSString *> *keys = [DKBuilderRegistry().allKeys sortedArrayUsingSelector:@selector(compare:)];
    NSMutableArray<AWESettingItemModel *> *items = [NSMutableArray array];
    for (NSString *key in keys) {
        if ([placed containsObject:key]) continue;
        AWESettingItemModel *item = DKSettingsBuildItem(key);
        if (!item) continue;
        DKSettingsPrepareItem(item, nil);
        [items addObject:item];
    }
    return items.count ? DKSettingsMakeSection(kDKUnplacedHeader, nil, items) : nil;
}

static AWESettingBaseViewController *DKMakeMainPage(void) {
    NSArray<DKSettingsSection *> *layout = DKSettingsLayoutMain();
    NSArray *list = [layout subarrayWithRange:NSMakeRange(1, layout.count - 1)];
    NSMutableArray *sections = [DKBuildSections(list) mutableCopy];
    AWESettingSectionModel *unplaced = DKBuildUnplacedSection();
    if (unplaced) [sections addObject:unplaced];

    AWESettingBaseViewController *page = DKMakeSettingsPage(@"Dye", sections);
    objc_setAssociatedObject(page, &kDKHeroHeaderKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKSearchSetPagePath(page, @[]);
    gSettingsPresenter = page;
    return page;
}

static void DKShowSettings(UIViewController *rootVC) {
    if (!rootVC) return;
    DKPushPage(rootVC, DKMakeMainPage());
}

void DKSettingsOpenMain(UIViewController *presenter) {
    UINavigationController *nav = presenter.navigationController;
    if (!nav || objc_getAssociatedObject(nav, &kDKOpenMainPendingKey)) return;
    objc_setAssociatedObject(nav, &kDKOpenMainPendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    __weak UINavigationController *weakNav = nav;
    __weak UIViewController *weakPresenter = presenter;
    dispatch_block_t open = ^{
        UINavigationController *navigation = weakNav;
        UIViewController *top = navigation.topViewController;
        UIViewController *owner = weakPresenter;
        while (owner && owner != top) owner = owner.parentViewController;
        if (owner && top.viewIfLoaded.window && navigation.visibleViewController == top
            && !navigation.transitionCoordinator && !navigation.presentedViewController
            && !top.presentedViewController && !DKPageViewModel(top)) {
            AWESettingBaseViewController *page = DKMakeMainPage();
            page.hidesBottomBarWhenPushed = YES;
            [navigation pushViewController:page animated:YES];
        }
        if (navigation) objc_setAssociatedObject(navigation, &kDKOpenMainPendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    };

    // 结束触摸分发后再打开。若宿主正在推入或返回，等转场完成后重新确认发起页仍可见。
    dispatch_async(dispatch_get_main_queue(), ^{
        id<UIViewControllerTransitionCoordinator> transition = weakNav.transitionCoordinator;
        if (transition && [transition animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
            dispatch_async(dispatch_get_main_queue(), open);
        }]) return;
        open();
    });
}

void DKSettingsPushSections(UIViewController *presenter, NSString *title, NSArray<AWESettingSectionModel *> *sections) {
    DKSettingsPushNotedSections(presenter, title, nil, sections);
}

void DKSettingsPushNotedSections(UIViewController *presenter, NSString *title, NSString *note,
                                 NSArray<AWESettingSectionModel *> *sections) {
    if (!presenter.navigationController || sections.count == 0) return;
    for (AWESettingSectionModel *section in sections) {
        for (AWESettingItemModel *item in section.itemArray) DKSettingsPrepareItem(item, nil);
    }
    AWESettingBaseViewController *page = DKMakeSettingsPage(title, sections);
    if (note.length) objc_setAssociatedObject(page, &kDKPageNoteKey, [note copy], OBJC_ASSOCIATION_COPY_NONATOMIC);
    DKPushPage(presenter, page);
}

void DKSettingsPushPage(UIViewController *presenter, NSString *title, NSString *sectionHeader,
                        NSArray<AWESettingItemModel *> *items) {
    if (items.count == 0) return;
    DKSettingsPushSections(presenter, title, @[ DKSettingsMakeSection(sectionHeader, nil, items) ]);
}

#pragma mark - 钩子

static AWESettingItemModel *DKOwnItemAtIndexPath(AWESettingBaseViewController *page, NSIndexPath *indexPath) {
    NSArray *sections = DKPageViewModel(page).sectionDataArray;
    if (indexPath.section >= (NSInteger)sections.count) return nil;
    NSArray *items = ((AWESettingSectionModel *)sections[indexPath.section]).itemArray;
    if (indexPath.row >= (NSInteger)items.count) return nil;
    AWESettingItemModel *item = items[indexPath.row];
    return DKSettingsIsOwnItem(item) ? item : nil;
}

%hook AWESettingBaseViewController

// 手动创建的设置页始终优先返回挂载的 Dye viewModel，避免宿主注入默认模型导致串页
- (AWESettingBaseViewModel *)viewModel {
    AWESettingBaseViewModel *owned = objc_getAssociatedObject(self, &kDKViewModelKey);
    if (owned) return owned;
    return %orig;
}

// 本插件的页面重新出现时（含从子页面返回）接回弹窗宿主，重算联动锁并刷新各行。
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (!DKPageViewModel(self)) return;
    gSettingsPresenter = self;
    if (self.isViewLoaded) {
        DKInsSyncNativeSystemTheme(self.view, !DKAppearanceFollowsDouyin());
    }
    DKSettingsReloadCurrentPage();
    DKSearchAttach(self);
}

// 页面消失时撤掉搜索入口与为圆钮预留的底部占位。
- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    if (!DKPageViewModel(self)) return;
    DKSearchDetach(self);
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    if (gSettingsPresenter == self) DKSmartCleanPlaybackEnvironmentDidChange();
}

// 跨页跳转后定位到目标行并闪现。
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (!DKPageViewModel(self)) return;
    DKSearchConsumePendingReveal(self);
}

- (void)viewDidLayoutSubviews {
    %orig;
    DKLayoutPageNote(self);
    DKLayoutHeroHeader(self);
    DKSearchUpdateInsets(self);
}

// 抖音点行时直接调 cellTappedBlock，不看 isEnable；灰显项在这里拦下。
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    AWESettingItemModel *item = DKPageViewModel(self) ? DKOwnItemAtIndexPath(self, indexPath) : nil;
    if (item && !item.isEnable) {
        [tableView deselectRowAtIndexPath:indexPath animated:NO];
        return;
    }
    %orig;
}

%new
- (BOOL)tableView:(UITableView *)tableView shouldHighlightRowAtIndexPath:(NSIndexPath *)indexPath {
    AWESettingItemModel *item = DKPageViewModel(self) ? DKOwnItemAtIndexPath(self, indexPath) : nil;
    return !(item && !item.isEnable);
}

%end

%group DKSettingsBaseViewModelLock
%hook AWESettingBaseViewModel

- (NSArray *)sectionDataArray {
    NSArray *owned = objc_getAssociatedObject(self, &kDKOwnedSectionsKey);
    if (owned) return owned;
    return %orig;
}

- (void)setSectionDataArray:(NSArray *)sectionDataArray {
    if (objc_getAssociatedObject(self, &kDKOwnedSectionsKey)) return;
    %orig;
}

%end
%end

// 在抖音设置主页插入 Dye 分区
%hook AWESettingsViewModel

- (NSArray *)sectionDataArray {
    NSArray *owned = objc_getAssociatedObject(self, &kDKOwnedSectionsKey);
    if (owned) return owned;
    NSArray *sections = %orig;
    if (![sections isKindOfClass:[NSArray class]]) return sections;

    BOOL isMainPage = NO, exists = NO;
    NSInteger colorStyle = 0;
    for (AWESettingSectionModel *s in sections) {
        if (![s respondsToSelector:@selector(sectionHeaderTitle)]) continue;
        if ([s.sectionHeaderTitle isEqualToString:@"账号"]) {
            isMainPage = YES;
            AWESettingItemModel *sample = [s respondsToSelector:@selector(itemArray)] ? s.itemArray.firstObject : nil;
            if ([sample respondsToSelector:@selector(colorStyle)] && sample.colorStyle != 0) {
                colorStyle = sample.colorStyle;
            }
        }
        if ([s.sectionHeaderTitle isEqualToString:@"Dye"]) exists = YES;
    }
    if (!isMainPage || exists) return sections;
    if (colorStyle == 0 && [self respondsToSelector:@selector(colorStyle)] && self.colorStyle != 0) {
        colorStyle = self.colorStyle;
    }
    if (colorStyle == 0) colorStyle = 2;

    AWESettingItemModel *entry = [[%c(AWESettingItemModel) alloc] init];
    entry.identifier = @"DYKiller";
    entry.title = @"Dye";
    entry.detail = DKVersionDisplayText();
    entry.type = 0;
    entry.svgIconImageName = @"ic_star_outlined_20";
    entry.cellType = 26;               // 可点击跳转型 cell
    entry.colorStyle = colorStyle;
    entry.isEnable = YES;

    __weak AWESettingsViewModel *weakSelf = self;
    entry.cellTappedBlock = ^{
        __strong AWESettingsViewModel *s = weakSelf;
        DKShowSettings((UIViewController *)s.controllerDelegate);
    };

    AWESettingSectionModel *newSection = [[%c(AWESettingSectionModel) alloc] init];
    newSection.itemArray = @[ entry ];
    newSection.type = 0;
    newSection.sectionHeaderHeight = 40;
    newSection.sectionHeaderTitle = @"Dye";

    NSMutableArray *result = [NSMutableArray arrayWithArray:sections];
    [result insertObject:newSection atIndex:0];
    return result;
}

- (void)setSectionDataArray:(NSArray *)sectionDataArray {
    if (objc_getAssociatedObject(self, &kDKOwnedSectionsKey)) return;
    %orig;
}

%end

%ctor {
    %init;
    Class baseVMCls = NSClassFromString(@"AWESettingBaseViewModel");
    if (baseVMCls
        && class_getInstanceMethod(baseVMCls, @selector(sectionDataArray))
        && class_getInstanceMethod(baseVMCls, @selector(setSectionDataArray:))) {
        %init(DKSettingsBaseViewModelLock);
    }
    [NSNotificationCenter.defaultCenter addObserverForName:DKPluginAppearanceDidChangeNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *note) {
        UIViewController *page = gSettingsPresenter;
        if (!page || !page.isViewLoaded) return;
        for (UIViewController *vc in page.navigationController.viewControllers ?: @[ page ]) {
            if (DKPageViewModel(vc) && vc.isViewLoaded) {
                DKInsSyncNativeSystemTheme(vc.view, !DKAppearanceFollowsDouyin());
            }
        }
        if (page.presentedViewController) {
            DKSettingsApplyAppearance(page.presentedViewController, page);
        }
        DKSettingsReloadCurrentPage();
    }];
}
