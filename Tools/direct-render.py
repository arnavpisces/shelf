"""Add the optional macOS presentation callbacks to the pinned mpv build."""
from pathlib import Path
import shutil

gpu = Path('mpv/video/out/gpu')
for header in ('shelf-frame.h', 'shelf-render.h'):
    shutil.copyfile(Path(__file__).with_name(header), gpu / header)

path = gpu / 'libmpv_gpu.c'
text = path.read_text()


def insert_after(anchor, addition):
    global text
    if text.count(anchor) != 1:
        raise RuntimeError('Review direct rendering for this mpv version')
    text = text.replace(anchor, anchor + '\n' + addition)


insert_after('#include "video/out/libmpv.h"', '#include "shelf-render.h"')
insert_after('struct priv {', '    struct shelf_layout shelf;')
insert_after('    gl_video_set_osd_source(p->renderer, vo ? vo->osd : NULL);',
             '    p->shelf.osd = vo ? vo->osd : NULL;')
insert_after('    gl_video_resize(p->renderer, src, dst, osd);', '''
    p->shelf.src = *src;
    p->shelf.dst = *dst;
    p->shelf.res = *osd;''')
for func, body in (
    ('get_target_size', '''        *out_w = shelf->width;
        *out_h = shelf->height;'''),
    ('render', '        shelf_display(&p->shelf, frame, shelf);')
):
    start = text.index('static int ' + func + '(')
    end = text.index('    struct priv *p = ctx->priv;', start)
    insert_after(text[start:end] + '    struct priv *p = ctx->priv;', '''
    struct shelf_frame *shelf = get_mpv_render_param(params, SHELF_FRAME_V1, NULL);
    if (shelf) {
''' + body + '''
        return 0;
    }''')
path.write_text(text)
