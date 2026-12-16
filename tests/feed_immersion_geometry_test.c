#include "../src/Features/VideoFullscreen/DKFeedImmersionGeometry.h"
#include "../src/Features/Interaction/DKInteractionMotion.h"
#include "../src/Features/NoteDetail/DKNoteBottomBarGeometry.h"

#include <stdio.h>
#include <stdlib.h>

static unsigned int checks;

static void expect(int condition, const char *name) {
    checks++;
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", name);
        exit(EXIT_FAILURE);
    }
}

static int close_to(double actual, double expected) {
    return isfinite(actual) && fabs(actual - expected) < 1e-7;
}

int main(void) {
    // 41.5 search playback, 4343. The HUD is already 873 while its children use 956.
    double edges[] = {868.6667 + 87, 530.6667 + 425, 756 + 200, 956.6667};
    for (int i = 0; i < 4; ++i) {
        double pinned = edges[i] - DKFeedHUDOverflow(edges[i], 873, 956);
        expect(close_to(pinned, edges[i] - 83), "seek restores the child before presentation");
        expect(!DKFeedHUDOverflow(pinned, 873, 956), "repeat layout cannot double lift");
    }
    expect(close_to(952.1 - DKFeedHUDOverflow(956, 873, 956), 869.1), "slider stays above composer");
    expect(close_to(DKFeedHUDOverflow(874, 791, 874), 83), "smaller viewport");
    expect(close_to(DKFeedHUDOverflow(896, 824, 896), 72), "nonstandard reserve");
    expect(!DKFeedHUDOverflow(956, 956, 956) && !DKFeedHUDOverflow(956, 465, 956), "no reserve or keyboard");
    expect(close_to(DKFeedHUDOverflow(904, 873, 956), 83)
           && !DKFeedHUDOverflow(904 - 83, 873, 956),
           "chapter or anchor inset stack laid out against 956 still lifts once");
    expect(close_to(DKFeedHUDOverflow(890, 873, 956), 83)
           && !DKFeedHUDOverflow(890 - 83, 873, 956),
           "wider bottom margin stack laid out against 956 lifts cleanly");
    expect(close_to(DKFeedHUDOverflow(812, 791, 874), 83)
           && !DKFeedHUDOverflow(812 - 83, 791, 874),
           "40.4 search detail HUD child laid out against 874 lifts cleanly");
    expect(!DKFeedHUDOverflow(880, 873, 956) && !DKFeedHUDOverflow(1000, 873, 956),
           "near-HUD tolerance and offscreen controls stay untouched");
    expect(DKFeedFirstPageStalled(956, 0, 0, 3, -87, -480, 0), "cold first flick with no table travel");
    expect(DKFeedFirstPageStalled(956, 36, 0, 5, -211, -110, 0.1), "cold start lost initial travel");
    expect(DKFeedFirstPageStalled(956, 178, 0, 1, 0, 0, 0), "translation reset before release");
    expect(!DKFeedFirstPageStalled(956, 60, 956, 1, -70, -720, 1), "no second advance");
    expect(!DKFeedFirstPageStalled(956, 60, 0, 1, -70, -70, 0), "gentle drag cancels");
    expect(!DKFeedFirstPageStalled(956, 200, 0, 2, -260, 100, 0), "reverse before release");
    expect(!DKFeedFirstPageStalled(956, 0, 0, 210, -100, -800, 1), "profile");
    expect(!DKFeedFirstPageStalled(956, -70, 0, 0, 70, 600, 0), "pull to refresh");
    expect(!DKFeedFirstPageStalled(956, 873, 956, 0, -220, -800, 1), "later row");
    expect(DKInteractionSwell(44, 44, 0) > DKInteractionSwell(390, 44, 1), "small control versus row");
    expect(DKInteractionShouldCancel(360, 52, 2, 10, 1), "scrolling a list releases the row");
    expect(!DKInteractionShouldCancel(40, 40, 16, 4, 0), "short press pull");
    expect(DKInteractionShouldCancel(44, 44, -62, 4, 0), "drag far outside cancels");
    double pull = DKInteractionPull(40, 18, 0);
    expect(pull > 0 && pull < 10 && close_to(-pull, DKInteractionPull(40, -18, 0)), "button follows both directions");
    expect(DKInteractionPull(40, 1000, 980) < 10, "bounded pull on a 40pt button");
    expect(close_to(DKInteractionPull(206, 18, 0), 0), "wide input stays put inside its bounds");
    expect(DKInteractionPull(206, 140, 37) > 0, "wide input follows past the edge");
    expect(DKInteractionStretch(40, 40, pull) > 1.05, "press stretches along the drag");
    expect(close_to(DKInteractionStretch(40, 40, 0), 1), "release has no residual stretch");
    expect(close_to(DKInteractionTabSwitchOffsetX(1, 1, 440), 0), "same tab produces zero glide");
    expect(DKInteractionTabSwitchOffsetX(1, 2, 440) > 25 && DKInteractionTabSwitchOffsetX(1, 2, 440) <= 46,
           "tab switch right glides from right within bounded range");
    expect(close_to(DKInteractionTabSwitchOffsetX(1, 4, 440), -DKInteractionTabSwitchOffsetX(4, 1, 440)),
           "tab switch left/right glide is strictly antisymmetric");
    expect(close_to(DKInteractionReplyUnfoldDelay(0), 0) && DKInteractionReplyUnfoldDelay(3) > DKInteractionReplyUnfoldDelay(1)
           && close_to(DKInteractionReplyUnfoldDelay(20), DKInteractionReplyUnfoldDelay(6)),
           "reply unfold stagger is bounded and monotonic");
    double settlePress = DKInteractionSpringSettleDuration(15.5, 0.58);
    double settleSheet = DKInteractionSpringSettleDuration(15.8, 0.66);
    expect(settlePress > 0.48 && settlePress < 0.95 && settleSheet > 0.42 && settleSheet < 0.85,
           "silky liquid glass springs settle smoothly without premature truncation");

    // 40.4 NoteDetail bottom bar (1797148060: barWidth=402, input={{12, 8.667}, {174, 40}}, stack={{192, 8}, {208, 41}})
    double widths[] = {375.0, 390.0, 402.0, 440.0};
    for (int i = 0; i < 4; ++i) {
        double w = widths[i];
        double stackW = 208.0;
        double stackX = w - 2.0 - stackW;
        double inputW = stackX - 18.0;
        DKNoteBottomCapsuleLayout layout = DKNoteComputeBottomCapsules(w, 12.0, 8.6667, inputW, 40.0,
                                                                       stackX, 8.0, stackW, 41.0);
        expect(layout.valid && close_to(layout.inputHeight, 46.0) && close_to(layout.actionsHeight, 46.0),
               "40.4 NoteDetail capsules have 46pt height");
        expect(layout.inputX >= 8.0 - 1e-6
               && layout.actionsX - (layout.inputX + layout.inputWidth) >= 6.0 - 1e-6
               && (layout.actionsX + layout.actionsWidth) <= w - 8.0 + 1e-6,
               "40.4 NoteDetail capsules keep edge and inter-capsule margins across screen widths");
        expect(layout.stackScale > 0.85 && layout.stackScale <= 1.0
               && stackW * layout.stackScale <= layout.actionsWidth - 4.0 + 1e-6,
               "40.4 NoteDetail 4-button stack fits inside right capsule without clipping");
    }
    expect(close_to(DKFeedInteractionScale(0, 874), 1), "resting page unchanged");
    expect(close_to(DKFeedInteractionScale(874, 874), 1), "offscreen page unchanged");
    expect(close_to(DKFeedInteractionScale(437, 874), 0.935), "bounded mid page scale");
    for (int point = 1; point <= 874; point++) {
        double s = DKFeedInteractionScale(point, 874);
        expect(s >= 0.935 && s <= 1 && close_to(s, DKFeedInteractionScale(point - 874, 874)),
               "incoming and outgoing pages match");
    }
    expect(DKFeedStalledUpwardFlick(874, 1806, 1748, 4, -62, -820, 0), "recover upward search flick");
    expect(DKFeedStalledUpwardFlick(956, 60, 0, 0, -62, 0, 0.8), "recover upward feed flick");
    expect(DKFeedStalledUpwardFlick(874, 1748, 1748, 2, -63, -710, 0), "recognized flick with no displacement");
    expect(!DKFeedStalledUpwardFlick(874, 1806, 2622, 4, -62, -820, 1), "already advancing");
    expect(!DKFeedStalledUpwardFlick(874, 1748, 1748, 2, -874, -710, 0), "do not skip a full drag");
    expect(!DKFeedStalledUpwardFlick(874, 1806, 1748, 4, -62, -80, 0.08), "slow release");
    expect(!DKFeedStalledUpwardFlick(874, 1806, 1748, 4, -62, 80, 0.9), "reverse before release");
    expect(!DKFeedStalledUpwardFlick(874, 1806, 1748, 90, -62, -820, 1), "profile swipe");
    expect(!DKFeedStalledUpwardFlick(874, -52, 0, 0, 52, 820, -0.8), "pull to refresh");
    expect(!DKFeedStalledUpwardFlick(874, 1806, 1748, 0, -250, -820, 1), "different starting offset");
    expect(!DKFeedStalledUpwardFlick(874, 1806, 1748, 0, -62, NAN, 1), "invalid input");
    expect(DKSearchViewportCanExpand(440, 873, 956, 873, 83), "mounted search input");
    expect(DKSearchViewportCanExpand(402, 791, 874, 791, 83), "smaller search screen");
    expect(!DKSearchViewportCanExpand(440, 956, 956, 873, 83), "do not expand twice");
    expect(!DKSearchViewportCanExpand(440, 873, 956, 465, 491), "editing keyboard");
    expect(!DKSearchViewportCanExpand(440, 873, 956, 830, 83), "transition frame");
    expect(!DKSearchViewportCanExpand(956, 357, 440, 357, 83), "landscape");
    expect(close_to(DKFeedOffsetAfterResize(1746, 1746, 873, 1912, 956), 1912), "same search item after expansion");
    expect(close_to(DKSearchNativePageHeight(440, 956, 956, 873, 83), 873), "expanded first, retain HUD height");
    expect(close_to(DKSearchNativePageHeight(440, 873, 956, 873, 83), 873), "bar first, identical HUD height");
    expect(close_to(DKFeedOffsetAfterResize(873, 873, 873, 956, 956), 956), "second search result stays selected");
    expect(close_to(DKFeedOffsetAfterResize(956, 956, 956, 873, 873), 873), "return from floating input without jumping");
    expect(close_to(DKSearchNativePageHeight(402, 874, 874, 791, 83), 791), "small expanded search");
    expect(!DKSearchNativePageHeight(440, 900, 956, 873, 83), "ignore transient table");
    expect(!DKSearchNativePageHeight(440, 956, 956, 465, 491), "ignore expanded keyboard");
    expect(close_to(DKFeedOffsetAfterResize(5238, 5238, 873, 5736, 956), 5736), "search capture row six");
    // 41.5 Reels, 11 rows at 956pt. A hold must not round to a page.
    expect(close_to(DKFeedFreeTargetY(431.5, 0.005, 0, 9560), 431.5), "hold at fractional offset");
    expect(close_to(DKFeedFreeTargetY(200, 0.2, 0, 9560), 399.8), "short flick stays within row");
    expect(close_to(DKFeedFreeTargetY(200, 3, 0, 9560), 3197), "multi-row flick");
    expect(close_to(DKFeedFreeTargetY(3197, -3, 0, 9560), 200), "reverse flick");
    expect(close_to(DKFeedFreeTargetY(50, -3, -18, 9560), -18), "respect top inset");
    expect(close_to(DKFeedFreeTargetY(9000, 2, 0, 9560), 9560), "stop at loaded content");
    expect(close_to(DKFeedFreeTargetY(0, 2, 0, -500), 0), "short feed");
    expect(close_to(DKFeedFreeTargetY(43, NAN, 0, 9560), 43), "invalid velocity");

    // 41.5.0, 440x956, item 6 of 15. Keep native fractional landings,
    // even if repeated flicks carry momentum beyond the simple projection.
    expect(close_to(DKFeedReleaseTargetY(4780, 2, 7296.25, 956, 0, 13384), 7296.25), "carry forward momentum");
    expect(close_to(DKFeedReleaseTargetY(7296.25, -2, 4932.75, 956, 0, 13384), 4932.75), "reverse native coast");
    expect(close_to(DKFeedReleaseTargetY(4780, 3, 5736, 956, 0, 13384), 7777), "ignore one-page clamp");
    expect(close_to(DKFeedReleaseTargetY(4780, -2, 5030, 956, 0, 13384), 2782), "reject stale direction");
    expect(close_to(DKFeedReleaseTargetY(4780, 2, 4780, 956, 0, 13384), 6778), "reject stalled target");
    expect(close_to(DKFeedReleaseTargetY(4780, 1, NAN, 956, 0, 13384), 5779), "missing proposal");
    expect(close_to(DKFeedReleaseTargetY(5050.5, 0, 5736, 956, 0, 13384), 5050.5), "rest without snapping");
    expect(close_to(DKFeedReleaseTargetY(12000, 3, 15600, 956, 0, 13384), 13384), "tail clamp");
    expect(close_to(DKFeedReleaseTargetY(80, -2, -330, 956, -18, 13384), -18), "top clamp");

    // 41.5 Reels: 956pt rows, 873pt native viewport, 12 loaded rows.
    expect(close_to(DKFeedReleaseTargetY(6692, 3, 7565, 956, 0, 10516), 9689), "short native viewport clamp");
    expect(close_to(DKFeedReleaseTargetY(6692, -3, 5736.75, 956, 0, 10516), 3695), "fractional reverse clamp");
    expect(close_to(DKFeedReleaseTargetY(6920, 2, 7647.25, 956, 0, 10516), 8918), "re-flick between rows");
    expect(close_to(DKFeedReleaseTargetY(6692, 0.2, 6870, 956, 0, 10516), 6870), "keep short native drift");
    expect(close_to(DKFeedReleaseTargetY(6692, 2, 9560, 956, 0, 10516), 9560), "retain longer aligned momentum");

    expect(close_to(DKFeedReleaseVelocity(0.5, -3000, 956), 3), "recover clipped flick");
    expect(close_to(DKFeedReleaseVelocity(0, 2000, 956), -2), "recover reverse flick");
    expect(close_to(DKFeedReleaseVelocity(3, -1500, 956), 3), "preserve faster momentum");
    expect(close_to(DKFeedReleaseVelocity(-2, -3000, 956), -2), "ignore stale opposite pan");
    expect(close_to(DKFeedReleaseVelocity(0, -400, 956), 0), "no synthetic slow drift");
    expect(close_to(DKFeedReleaseVelocity(1, NAN, 956), 1), "missing pan speed");

    // 41.1 diagnostic capture: a 873pt viewport inside a 956pt root leaves
    // exactly 83pt of the root background beneath the floating glass bar.
    expect(DKFeedHasBottomBarGap(873.0, 956.0, 83.0),
           "captured 83pt reservation is owned by the floating bottom bar");
    expect(!DKFeedHasBottomBarGap(600.0, 956.0, 83.0),
           "native comment-panel shrink is not a bottom-bar reservation");
    expect(!DKFeedHasBottomBarGap(0.0, 956.0, 83.0),
           "an unready feed cannot establish a native-height baseline");
    expect(!DKFeedHasBottomBarGap(873.0, 0.0, 83.0),
           "an unready container does not stretch a valid feed");
    expect(!DKFeedHasBottomBarGap(873.0, 956.0, 0.0),
           "a missing bottom bar does not own the gap");
    expect(!DKFeedHasBottomBarGap(956.0, 956.0, 83.0),
           "an already full-height feed needs no repeated expansion");
    expect(!DKFeedHasBottomBarGap(955.6, 956.0, 83.0),
           "subpixel empty space does not activate immersion");
    expect(DKFeedHasBottomBarGap(872.6, 956.0, 83.0),
           "bottom-bar pixel alignment accepts a subpixel gap excess");
    expect(!DKFeedHasBottomBarGap(872.4, 956.0, 83.0),
           "a gap exceeding the bar reservation is rejected");
    expect(!DKFeedHasBottomBarGap(400.0, 956.0, 600.0),
           "an incomplete layout below half the container is rejected");
    expect(!DKFeedHasBottomBarGap(NAN, 956.0, 83.0),
           "nonfinite feed geometry is rejected");
    expect(!DKFeedHasBottomBarGap(873.0, INFINITY, 83.0),
           "nonfinite container geometry is rejected");
    expect(!DKFeedHasBottomBarGap(873.0, 956.0, NAN),
           "nonfinite bar geometry is rejected");
    expect(close_to(DKFeedImmersiveRowHeight(873.0, 873.0, 956.0), 956.0),
           "captured full-page row covers the 83pt bottom gap");
    expect(close_to(DKFeedImmersiveRowHeight(956.0, 873.0, 956.0), 956.0),
           "already expanded rows do not accumulate another bottom inset");
    expect(close_to(DKFeedImmersiveRowHeight(320.0, 873.0, 956.0), 320.0),
           "special-height card keeps its native height");
    expect(close_to(DKFeedImmersiveRowHeight(-1.0, 873.0, 956.0), -1.0),
           "automatic row height remains automatic");
    expect(close_to(DKFeedImmersiveRowHeight(0.0, 873.0, 956.0), 0.0),
           "unready row height remains unready");
    expect(close_to(DKFeedImmersiveRowHeight(873.0, 0.0, 956.0), 873.0),
           "missing native baseline does not opt a row into immersion");
    expect(close_to(DKFeedImmersiveRowHeight(873.0, 873.0, 873.0), 873.0),
           "a restored viewport has no extra height to apply");
    expect(close_to(DKFeedImmersiveRowHeight(873.0, 873.0, 873.4), 873.0),
           "subpixel viewport noise does not cause expansion");
    expect(close_to(DKFeedImmersiveRowHeight(872.51, 873.0, 956.0), 956.0),
           "3x pixel-alignment drift still matches a full-page row");
    expect(close_to(DKFeedImmersiveRowHeight(872.49, 873.0, 956.0), 872.49),
           "a row outside the baseline tolerance remains native");
    expect(close_to(DKFeedImmersiveRowHeight(955.51, 873.0, 956.0), 956.0),
           "already expanded subpixel rows normalize only once");
    expect(isnan(DKFeedImmersiveRowHeight(NAN, 873.0, 956.0)),
           "nonfinite native height is returned unchanged");
    expect(close_to(DKFeedImmersiveRowHeight(873.0, NAN, 956.0), 873.0),
           "nonfinite baseline prevents row correction");
    expect(close_to(DKFeedImmersiveRowHeight(873.0, 873.0, INFINITY), 873.0),
           "nonfinite viewport prevents row correction");

    // The anchor is the actual row rect, not offset / one assumed row height.
    double old_origin = 5.0 * 873.0;
    double new_origin = 5.0 * 956.0;
    expect(close_to(DKFeedOffsetAfterResize(old_origin, old_origin, 873.0,
                                          new_origin, 956.0), new_origin),
           "page index five remains at its top after expansion");
    double old_offset = old_origin + 0.25 * 873.0;
    double new_offset = DKFeedOffsetAfterResize(old_offset, old_origin, 873.0,
                                               new_origin, 956.0);
    expect(close_to(new_offset, new_origin + 0.25 * 956.0),
           "a partially scrolled page keeps its within-row position");
    expect(close_to(DKFeedOffsetAfterResize(new_offset, new_origin, 956.0,
                                          old_origin, 873.0), old_offset),
           "disabling immersion restores the same row and scroll position");

    // A 300pt card before two full-page rows breaks the uniform-row assumption.
    old_origin = 300.0 + 2.0 * 873.0;
    new_origin = 300.0 + 2.0 * 956.0;
    expect(close_to(DKFeedOffsetAfterResize(old_origin + 436.5, old_origin, 873.0,
                                          new_origin, 956.0), new_origin + 478.0),
           "preceding special cards do not change the selected content row");
    expect(close_to(DKFeedOffsetAfterResize(1000.0, 873.0, 300.0,
                                          956.0, 300.0), 1083.0),
           "a special-card anchor moves by its actual row-origin change");
    expect(close_to(DKFeedOffsetAfterResize(100.0, 0.0, 0.0, 0.0, 956.0), 100.0),
           "unready old geometry does not produce a divide-by-zero offset");
    expect(close_to(DKFeedOffsetAfterResize(100.0, 0.0, 873.0, 0.0, 0.0), 100.0),
           "unready destination geometry leaves the current offset alone");
    expect(close_to(DKFeedOffsetAfterResize(100.0, NAN, 873.0, 0.0, 956.0), 100.0),
           "nonfinite row geometry leaves the current offset alone");
    expect(isnan(DKFeedOffsetAfterResize(NAN, 0.0, 873.0, 0.0, 956.0)),
           "nonfinite source offset is not converted into a plausible new row");

    // 41.5.0 search detail regression (capture 1797343520): 29 rows expanded from
    // 873pt to 956pt behind the 83pt comment bar. Continuous offset-to-index
    // mapping must track the true 956pt UITableView row geometry (not stale 873pt
    // cache where row 6 lands 498pt short halfway between two videos and row 12
    // lands at 10559 = 11*873 + 956 instead of 11472 = 12*956).
    expect(close_to(DKDetailContinuousIndexForOffsetY(0.0, 29, 0, 0.0, 956.0, 0.0, 956.0, 28.0 * 956.0, 956.0, 1), 0.0),
           "search detail row 0 start");
    expect(close_to(DKDetailContinuousIndexForOffsetY(478.0, 29, 0, 0.0, 956.0, 0.0, 956.0, 28.0 * 956.0, 956.0, 1), 0.5),
           "search detail mid swipe row 0->1");
    expect(close_to(DKDetailContinuousIndexForOffsetY(956.0, 29, 1, 956.0, 956.0, 0.0, 956.0, 28.0 * 956.0, 956.0, 1), 1.0),
           "search detail row 1 exact snap");
    expect(close_to(DKDetailContinuousIndexForOffsetY(5736.0, 29, 6, 5736.0, 956.0, 0.0, 956.0, 28.0 * 956.0, 956.0, 1), 6.0),
           "search detail row 6 exact snap without 498pt half-page drift");
    expect(close_to(DKDetailContinuousIndexForOffsetY(11472.0, 29, 12, 11472.0, 956.0, 0.0, 956.0, 28.0 * 956.0, 956.0, 1), 12.0),
           "search detail row 12 exact snap at 11472");
    expect(close_to(DKDetailContinuousIndexForOffsetY(-43.0, 29, 0, 0.0, 956.0, 0.0, 956.0, 28.0 * 956.0, 956.0, 1), 0.0),
           "search detail top bounce clamped when native clamps");
    expect(close_to(DKDetailContinuousIndexForOffsetY(-478.0, 29, 0, 0.0, 956.0, 0.0, 956.0, 28.0 * 956.0, 956.0, 0), -0.5),
           "search detail top bounce unclamped when native unclamped");
    // Mixed-height card (320pt special card at row 1, 956pt video at row 2 starting at 1276pt):
    expect(close_to(DKDetailContinuousIndexForOffsetY(1116.0, 10, 1, 956.0, 320.0, 0.0, 956.0, 8924.0, 956.0, 1), 1.5),
           "search detail mixed-height special card midpoint");
    expect(close_to(DKDetailContinuousIndexForOffsetY(1276.0, 10, 2, 1276.0, 956.0, 0.0, 956.0, 8924.0, 956.0, 1), 2.0),
           "search detail video row after mixed-height special card");

    printf("PASS: %u feed immersion geometry checks\n", checks);
    return EXIT_SUCCESS;
}
