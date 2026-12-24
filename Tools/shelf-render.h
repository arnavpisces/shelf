// Included only in the pinned libmpv GPU backend. mpv still owns frame
// scheduling, aspect, seek/reset, track selection and subtitle composition.
#include "sub/osd.h"
#include "video/mp_image.h"
#include "shelf-frame.h"

__attribute__((visibility("default"))) int mpv_shelf_direct_v1(void);
int mpv_shelf_direct_v1(void) { return 1; }

struct shelf_layout {
    struct mp_rect src, dst;
    struct mp_osd_res res;
    struct osd_state *osd;
};

static void shelf_display(struct shelf_layout *layout, struct vo_frame *frame,
                          struct shelf_frame *out)
{
    struct mp_image *img = frame->current;
    if (!img || img->imgfmt != IMGFMT_VIDEOTOOLBOX || !img->planes[3])
        return;
    struct mp_image_params *p = &img->params;
    struct mp_rect src = layout->src, d = layout->dst;
    // Keep mpv's existing processing for rotation, crops, HDR, wide gamut
    // and unusual matrices. Do not guess colour conversions in the app.
    if (p->rotate || p->vflip || src.x0 || src.y0 ||
        src.x1 != img->w || src.y1 != img->h ||
        p->color.transfer != PL_COLOR_TRC_BT_1886 ||
        p->color.primaries != PL_COLOR_PRIM_BT_709 ||
        p->repr.sys != PL_COLOR_SYSTEM_BT_709 ||
        d.x1 <= d.x0 || d.y1 <= d.y0)
        return;
    if (!out->display(out->owner, img->planes[3], d.x0, d.y0, d.x1-d.x0, d.y1-d.y0))
        return;
    out->presented = true;
    if (!layout->osd) return;
    const bool formats[SUBBITMAP_COUNT] = { [SUBBITMAP_BGRA] = true };
    struct sub_bitmap_list *list = osd_render(layout->osd, layout->res, img->pts, 0, formats);
    if (list && out->begin_overlay(out->owner, list->change_id)) {
        for (int i = 0; i < list->num_items; i++) {
            struct sub_bitmaps *item = list->items[i];
            for (int k = 0; k < item->num_parts; k++) {
                struct sub_bitmap *b = &item->parts[k];
                out->bitmap(out->owner, b->bitmap, b->stride, b->w, b->h,
                            b->x, b->y, b->dw, b->dh);
            }
        }
    }
    talloc_free(list);
}
