#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include "../src/Shared/DKSheetGeometry.h"
#include "../src/Features/Profile/DKProfileMixGeometry.h"
#include "../src/Features/TabBar/DKDockLabels.h"
#include "../src/Features/PublishInfo/DKCommentRegionPolicy.h"
#include "../src/Features/Flame/DKFlamePolicy.h"

static void panels(void) {
    const double widths[] = {320,375,393,430,440,768,956};
    for (unsigned i=0; i<sizeof(widths)/sizeof(widths[0]); ++i) {
        double w = widths[i], side = DKSheetSide(w), width = w - 2*side;
        assert(width <= 420 && side >= 10 && w - (side + width) == side);
        double r = DKSheetRadius(width, 640, side, 34);
        assert(r > 30 && r < width/2);
        assert(!DKSheetHit(0,0,width,640,r) && !DKSheetHit(width,640,width,640,r));
        assert(DKSheetHit(r,0,width,640,r) && DKSheetHit(width/2,320,width,640,r));
        assert(DKMenuRestY(956,560,34,59) + 560 == 918);
        assert(DKMenuRestY(660,600,34,48) == 48);
    }
    // Device capture 3227: editor bottom at 472.67, accessory at 568.
    double offset = DKEditorLift(112., 568.-360.6667);
    assert(fabs(360.6667 + 112 - offset + 4 - 558) < 1e-5);
    double bottom = DKSheetBottom(956.,34.);
    assert(bottom == 939. && bottom - 82 > 305.92);
    assert(DKMixLeadingReservation(0.,60.) == 60.);
    assert(DKMixLeadingReservation(0.,0.) == 0.);
    assert(DKMixLeadingReservation(66.,60.) == 0.);
}

static void captions(void) {
    const char *messages[] = {"消息","Messages","Messages","Nachrichten","Сообщения","メッセージ"};
    const char *friends[] = {"朋友","Friends","Amis","Freunde","Друзья","友達"};
    for (int i=0; i<6; ++i) {
        assert(!strcmp(DKDockCaption(i,2),messages[i]));
        assert(!strcmp(DKDockCaption(i,5),friends[i]));
        for (int j=0; j<=5; ++j) assert(strlen(DKDockCaption(i,j))>0);
    }
    assert(!strcmp(DKDockCaption(3,3),"Suche"));
    assert(!strcmp(DKDockCaption(2,1),"Vidéos"));
    assert(!strcmp(DKDockCaption(5,4),"マイページ"));
    assert(!strcmp(DKDockCaption(99,0),"首页"));
}

static void regions(void) {
    assert(DKCommentRegionMatches("广东","广东","广州"));
    assert(!DKCommentRegionMatches("江苏","广东","广州"));
    assert(DKCommentRegionMatches("成都","四川","成都"));
    assert(DKCommentMunicipality("北京") && DKCommentMunicipality("上海"));
    assert(DKCommentMunicipality("重庆") && DKCommentMunicipality("天津"));
    assert(!DKCommentMunicipality("江苏"));
    assert(!DKCommentMayUseCode(false,false,"440100"));
    assert(DKCommentMayUseCode(false,true,"320800"));
    assert(DKCommentMayUseCode(true,false,"450100"));
    assert(!DKCommentMayUseCode(true,true,"5101xy"));
    assert(!DKCommentMayUseCode(true,true,NULL));
}

static void flames(void) {
    assert(DKFlameFriend(true,1,0) && DKFlameFriend(true,-1,4));
    assert(!DKFlameFriend(false,1,1) && !DKFlameFriend(true,0,45) && !DKFlameFriend(true,-1,0));
    assert(DKFlameDue(true,1200,1201,false) && !DKFlameDue(true,1200,1199,false));
    assert(!DKFlameDue(true,1200,1201,true) && !DKFlameDue(false,1200,1201,false));
    assert(DKFlameMaySend(1,1,2,true,true,true,false,true));
    assert(!DKFlameMaySend(1,3,2,true,true,true,false,true));
    assert(!DKFlameMaySend(1,1,1,true,true,true,false,true));
    assert(!DKFlameMaySend(1,1,2,false,true,true,false,true));
    assert(!DKFlameMaySend(1,1,2,true,false,true,false,true));
    assert(!DKFlameMaySend(1,1,2,true,true,false,false,true));
    assert(!DKFlameMaySend(1,1,2,true,true,true,true,true));
    assert(!DKFlameMaySend(1,1,2,true,true,true,false,false));
    assert(DKFlameConfirmed(true,false,true,123,1,1));
    assert(!DKFlameConfirmed(false,false,true,123,1,1));
    assert(!DKFlameConfirmed(true,true,true,123,1,1));
    assert(!DKFlameConfirmed(true,false,false,123,1,1));
    assert(!DKFlameConfirmed(true,false,true,0,1,1));
    assert(!DKFlameConfirmed(true,false,true,123,1,2));
}

int main(void) {
    panels(); captions(); regions(); flames();
    puts("DYe 3.1.4 panel, caption, comment and IM policy checks passed");
    return 0;
}
