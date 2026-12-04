#include "polydemux.h"

#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <errno.h>

#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/avutil.h>
#include <libavutil/channel_layout.h>
#include <libavutil/mathematics.h>
#include <libavutil/pixfmt.h>
#include <libswresample/swresample.h>

struct PDHandle {
    AVFormatContext *fmt;
    int vindex;
    int aindex;
    AVCodecContext *actx;
    SwrContext *swr;
    AVChannelLayout swr_in_layout;
    int swr_in_format;
    int swr_in_rate;
    AVPacket *pkt;
    AVFrame *frame;
    float *abuf;          // samlet lyd fra én pakke
    int abuf_cap;         // i frames
    double next_audio_pts;
    int out_rate;
    // software-afkodning af billedet (bruges kun fra afkode-tråden)
    AVCodecContext *vctx;
    AVFrame *vframe;
    AVPacket *vpkt;
};

static void copy_name(char *dst, size_t cap, const char *src) {
    if (!src) { dst[0] = 0; return; }
    strncpy(dst, src, cap - 1);
    dst[cap - 1] = 0;
}

PDHandle *pd_open(const char *path, PDInfo *info) {
    if (!path || !info) return NULL;
    memset(info, 0, sizeof(*info));

    PDHandle *h = calloc(1, sizeof(PDHandle));
    if (!h) return NULL;
    h->vindex = -1;
    h->aindex = -1;
    h->swr_in_format = -1;

    if (avformat_open_input(&h->fmt, path, NULL, NULL) < 0) { free(h); return NULL; }
    if (avformat_find_stream_info(h->fmt, NULL) < 0) { pd_close(h); return NULL; }

    h->vindex = av_find_best_stream(h->fmt, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
    h->aindex = av_find_best_stream(h->fmt, AVMEDIA_TYPE_AUDIO, -1, h->vindex, NULL, 0);
    if (h->vindex < 0) h->vindex = -1;
    if (h->aindex < 0) h->aindex = -1;

    // alt andet end valgt video/lyd springes over allerede i demuxeren
    for (unsigned i = 0; i < h->fmt->nb_streams; i++) {
        if ((int)i != h->vindex && (int)i != h->aindex)
            h->fmt->streams[i]->discard = AVDISCARD_ALL;
    }

    if (h->fmt->duration > 0)
        info->duration = (double)h->fmt->duration / AV_TIME_BASE;

    // --- video
    if (h->vindex >= 0) {
        AVStream *vs = h->fmt->streams[h->vindex];
        AVCodecParameters *p = vs->codecpar;
        info->width = p->width;
        info->height = p->height;
        copy_name(info->video_codec_name, sizeof(info->video_codec_name), avcodec_get_name(p->codec_id));

        AVRational sar = av_guess_sample_aspect_ratio(h->fmt, vs, NULL);
        double s = (sar.num > 0 && sar.den > 0) ? (double)sar.num / sar.den : 1.0;
        info->display_aspect = (p->height > 0) ? (p->width * s) / p->height : 16.0 / 9.0;

        int annexb = p->extradata_size >= 4 && p->extradata[0] == 0 && p->extradata[1] == 0 &&
                     (p->extradata[2] == 1 || (p->extradata[2] == 0 && p->extradata[3] == 1));
        if (p->codec_id == AV_CODEC_ID_H264 && p->extradata_size > 0 && !annexb)
            info->video_codec = PD_VIDEO_H264;
        else if (p->codec_id == AV_CODEC_ID_HEVC && p->extradata_size > 0 && !annexb)
            info->video_codec = PD_VIDEO_HEVC;
        else
            info->video_codec = PD_VIDEO_UNSUPPORTED;

        info->extradata = p->extradata;
        info->extradata_size = p->extradata_size;
    }

    // --- lyd (afkodes her, så DTS/AC-3/TrueHD m.fl. også virker)
    if (h->aindex >= 0) {
        AVCodecParameters *p = h->fmt->streams[h->aindex]->codecpar;
        const AVCodec *dec = avcodec_find_decoder(p->codec_id);
        copy_name(info->audio_codec_name, sizeof(info->audio_codec_name), avcodec_get_name(p->codec_id));
        if (dec) {
            h->actx = avcodec_alloc_context3(dec);
            if (h->actx && avcodec_parameters_to_context(h->actx, p) >= 0 &&
                avcodec_open2(h->actx, dec, NULL) >= 0) {
                info->has_audio = 1;
                info->audio_channels = p->ch_layout.nb_channels;
                h->out_rate = p->sample_rate > 0 ? p->sample_rate : 48000;
                info->sample_rate = h->out_rate;
            } else {
                avcodec_free_context(&h->actx);
                h->aindex = -1;
            }
        } else {
            h->aindex = -1;
        }
    }

    h->pkt = av_packet_alloc();
    h->frame = av_frame_alloc();
    h->next_audio_pts = 0;
    if (!h->pkt || !h->frame) { pd_close(h); return NULL; }
    return h;
}

static int ensure_swr(PDHandle *h, AVFrame *f) {
    int same = h->swr &&
               h->swr_in_format == f->format &&
               h->swr_in_rate == f->sample_rate &&
               av_channel_layout_compare(&h->swr_in_layout, &f->ch_layout) == 0;
    if (same) return 0;

    swr_free(&h->swr);
    av_channel_layout_uninit(&h->swr_in_layout);

    AVChannelLayout out = AV_CHANNEL_LAYOUT_STEREO;
    AVChannelLayout in = {0};
    if (f->ch_layout.nb_channels > 0 && f->ch_layout.order != AV_CHANNEL_ORDER_UNSPEC) {
        av_channel_layout_copy(&in, &f->ch_layout);
    } else {
        av_channel_layout_default(&in, f->ch_layout.nb_channels > 0 ? f->ch_layout.nb_channels : 2);
    }
    int r = swr_alloc_set_opts2(&h->swr, &out, AV_SAMPLE_FMT_FLT, h->out_rate,
                                &in, (enum AVSampleFormat)f->format, f->sample_rate, 0, NULL);
    if (r < 0 || swr_init(h->swr) < 0) {
        swr_free(&h->swr);
        av_channel_layout_uninit(&in);
        return -1;
    }
    h->swr_in_layout = in;
    h->swr_in_format = f->format;
    h->swr_in_rate = f->sample_rate;
    return 0;
}

static int ensure_abuf(PDHandle *h, int frames) {
    if (frames <= h->abuf_cap) return 0;
    int cap = frames * 2;
    float *nb = realloc(h->abuf, (size_t)cap * 2 * sizeof(float));
    if (!nb) return -1;
    h->abuf = nb;
    h->abuf_cap = cap;
    return 0;
}

/// Afkod én lydpakke til stereo float. Returnerer antal frames (0 = intet endnu).
static int decode_audio(PDHandle *h, AVPacket *pkt, double *pts_out) {
    AVStream *as = h->fmt->streams[h->aindex];
    double pkt_pts = (pkt->pts != AV_NOPTS_VALUE) ? pkt->pts * av_q2d(as->time_base) : h->next_audio_pts;
    *pts_out = pkt_pts;

    if (avcodec_send_packet(h->actx, pkt) < 0) return 0;

    int total = 0;
    while (avcodec_receive_frame(h->actx, h->frame) == 0) {
        AVFrame *f = h->frame;
        if (ensure_swr(h, f) < 0) { av_frame_unref(f); continue; }
        int want = swr_get_out_samples(h->swr, f->nb_samples);
        if (want <= 0) { av_frame_unref(f); continue; }
        if (ensure_abuf(h, total + want) < 0) { av_frame_unref(f); break; }
        uint8_t *outp = (uint8_t *)(h->abuf + (size_t)total * 2);
        int got = swr_convert(h->swr, &outp, want, (const uint8_t **)f->extended_data, f->nb_samples);
        if (got > 0) total += got;
        av_frame_unref(f);
    }
    if (total > 0) h->next_audio_pts = pkt_pts + (double)total / h->out_rate;
    return total;
}

int pd_read(PDHandle *h, PDPacket *out) {
    if (!h || !out) return -1;
    memset(out, 0, sizeof(*out));

    for (;;) {
        av_packet_unref(h->pkt);
        int r = av_read_frame(h->fmt, h->pkt);
        if (r == AVERROR_EOF) return 0;
        if (r < 0) {
            if (h->fmt->pb && h->fmt->pb->eof_reached) return 0;
            return -1;
        }

        if (h->pkt->stream_index == h->vindex) {
            AVStream *vs = h->fmt->streams[h->vindex];
            int64_t ts = h->pkt->pts != AV_NOPTS_VALUE ? h->pkt->pts : h->pkt->dts;
            if (ts == AV_NOPTS_VALUE) continue;
            out->kind = PD_KIND_VIDEO;
            out->data = h->pkt->data;
            out->size = h->pkt->size;
            out->pts = ts * av_q2d(vs->time_base);
            out->keyframe = (h->pkt->flags & AV_PKT_FLAG_KEY) ? 1 : 0;
            return 1;
        }

        if (h->pkt->stream_index == h->aindex && h->actx) {
            double pts = 0;
            int frames = decode_audio(h, h->pkt, &pts);
            if (frames <= 0) continue;
            out->kind = PD_KIND_AUDIO;
            out->data = (const uint8_t *)h->abuf;
            out->size = frames * 2 * (int)sizeof(float);
            out->frames = frames;
            out->pts = pts;
            return 1;
        }
    }
}

int pd_seek(PDHandle *h, double seconds) {
    if (!h) return -1;
    if (seconds < 0) seconds = 0;
    int64_t ts = (int64_t)(seconds * AV_TIME_BASE);
    int r = av_seek_frame(h->fmt, -1, ts, AVSEEK_FLAG_BACKWARD);
    if (h->actx) avcodec_flush_buffers(h->actx);
    if (h->vctx) avcodec_flush_buffers(h->vctx);
    if (h->swr) {
        swr_free(&h->swr);
        av_channel_layout_uninit(&h->swr_in_layout);
        h->swr_in_format = -1;
    }
    h->next_audio_pts = seconds;
    return r;
}

void pd_close(PDHandle *h) {
    if (!h) return;
    if (h->pkt) av_packet_free(&h->pkt);
    if (h->frame) av_frame_free(&h->frame);
    if (h->actx) avcodec_free_context(&h->actx);
    if (h->vctx) avcodec_free_context(&h->vctx);
    if (h->vframe) av_frame_free(&h->vframe);
    if (h->vpkt) av_packet_free(&h->vpkt);
    swr_free(&h->swr);
    av_channel_layout_uninit(&h->swr_in_layout);
    if (h->fmt) avformat_close_input(&h->fmt);
    free(h->abuf);
    free(h);
}

// ---------------------------------------------------------------------------
// software-afkodning af billedet

int pd_enable_video_decode(PDHandle *h, int threads) {
    if (!h || h->vindex < 0) return -1;
    if (h->vctx) return 0;
    AVCodecParameters *p = h->fmt->streams[h->vindex]->codecpar;
    const AVCodec *dec = avcodec_find_decoder(p->codec_id);
    if (!dec) return -1;
    AVCodecContext *c = avcodec_alloc_context3(dec);
    if (!c) return -1;
    if (avcodec_parameters_to_context(c, p) < 0) { avcodec_free_context(&c); return -1; }
    c->thread_count = threads;                     // 0 = automatisk
    c->thread_type = FF_THREAD_FRAME | FF_THREAD_SLICE;
    if (avcodec_open2(c, dec, NULL) < 0) { avcodec_free_context(&c); return -1; }
    h->vctx = c;
    h->vframe = av_frame_alloc();
    h->vpkt = av_packet_alloc();
    if (!h->vframe || !h->vpkt) { avcodec_free_context(&h->vctx); return -1; }
    return 0;
}

int pd_decode_send(PDHandle *h, const uint8_t *data, int size, double pts, int keyframe) {
    if (!h || !h->vctx) return -1;
    int r;
    if (!data) {
        r = avcodec_send_packet(h->vctx, NULL);        // filen er slut: tøm afkoderen
    } else {
        av_packet_unref(h->vpkt);
        if (av_new_packet(h->vpkt, size) < 0) return -1;
        memcpy(h->vpkt->data, data, (size_t)size);
        AVRational tb = h->fmt->streams[h->vindex]->time_base;
        h->vpkt->pts = (int64_t)llround(pts / av_q2d(tb));
        h->vpkt->dts = AV_NOPTS_VALUE;
        if (keyframe) h->vpkt->flags |= AV_PKT_FLAG_KEY;
        r = avcodec_send_packet(h->vctx, h->vpkt);
    }
    if (r == 0) return 1;
    if (r == AVERROR(EAGAIN)) return 0;
    if (r == AVERROR_EOF) return 0;
    return -1;
}

int pd_decode_receive(PDHandle *h, PDPacket *out) {
    if (!h || !h->vctx || !out) return -1;
    memset(out, 0, sizeof(*out));
    int r = avcodec_receive_frame(h->vctx, h->vframe);
    if (r == AVERROR(EAGAIN)) return 0;
    if (r < 0) return -1;                                 // AVERROR_EOF: tømt
    AVStream *vs = h->fmt->streams[h->vindex];
    int64_t ts = h->vframe->best_effort_timestamp;
    if (ts == AV_NOPTS_VALUE) ts = h->vframe->pts;
    out->kind = PD_KIND_FRAME;
    out->pts = ts != AV_NOPTS_VALUE ? ts * av_q2d(vs->time_base) : 0;
    out->width = h->vframe->width;
    out->height = h->vframe->height;
    return 1;
}

void pd_decode_flush(PDHandle *h) {
    if (h && h->vctx) avcodec_flush_buffers(h->vctx);
}

void pd_set_skip(PDHandle *h, int level) {
    if (!h || !h->vctx) return;
    h->vctx->skip_frame = level >= 1 ? AVDISCARD_NONREF : AVDISCARD_DEFAULT;
}

int pd_frame_to_nv12(PDHandle *h, uint8_t *y, int ystride, uint8_t *uv, int uvstride, int width, int height) {
    if (!h || !h->vframe || !h->vframe->data[0]) return -1;
    AVFrame *f = h->vframe;
    int w = width < f->width ? width : f->width;
    int hh = height < f->height ? height : f->height;
    int cw = (w + 1) / 2, ch = (hh + 1) / 2;

    switch (f->format) {
    case AV_PIX_FMT_YUV420P:
    case AV_PIX_FMT_YUVJ420P: {
        for (int r = 0; r < hh; r++)
            memcpy(y + (size_t)r * ystride, f->data[0] + (size_t)r * f->linesize[0], (size_t)w);
        for (int r = 0; r < ch; r++) {
            const uint8_t *u = f->data[1] + (size_t)r * f->linesize[1];
            const uint8_t *v = f->data[2] + (size_t)r * f->linesize[2];
            uint8_t *d = uv + (size_t)r * uvstride;
            for (int i = 0; i < cw; i++) { d[2 * i] = u[i]; d[2 * i + 1] = v[i]; }
        }
        return 0;
    }
    case AV_PIX_FMT_YUV420P10LE: {
        // 10-bit → 8-bit (skærmen er alligevel 8-bit SDR)
        for (int r = 0; r < hh; r++) {
            const uint16_t *s = (const uint16_t *)(f->data[0] + (size_t)r * f->linesize[0]);
            uint8_t *d = y + (size_t)r * ystride;
            for (int i = 0; i < w; i++) d[i] = (uint8_t)(s[i] >> 2);
        }
        for (int r = 0; r < ch; r++) {
            const uint16_t *u = (const uint16_t *)(f->data[1] + (size_t)r * f->linesize[1]);
            const uint16_t *v = (const uint16_t *)(f->data[2] + (size_t)r * f->linesize[2]);
            uint8_t *d = uv + (size_t)r * uvstride;
            for (int i = 0; i < cw; i++) { d[2 * i] = (uint8_t)(u[i] >> 2); d[2 * i + 1] = (uint8_t)(v[i] >> 2); }
        }
        return 0;
    }
    case AV_PIX_FMT_NV12: {
        for (int r = 0; r < hh; r++)
            memcpy(y + (size_t)r * ystride, f->data[0] + (size_t)r * f->linesize[0], (size_t)w);
        for (int r = 0; r < ch; r++)
            memcpy(uv + (size_t)r * uvstride, f->data[1] + (size_t)r * f->linesize[1], (size_t)cw * 2);
        return 0;
    }
    default:
        return -2;  // andet billedformat (fx 4:2:2/4:4:4) understøttes ikke
    }
}

// ---------------------------------------------------------------------------
// 10-bånds EQ (31 Hz – 16 kHz, en oktav mellem båndene)

#define PD_EQ_BANDS 10
#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif
static const double pd_eq_freqs[PD_EQ_BANDS] = { 31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000 };

typedef struct { double b0, b1, b2, a1, a2; int active; } PDBiquad;
typedef struct { double x1, x2, y1, y2; } PDBiquadState;

struct PDEq {
    double rate;
    volatile float target[PD_EQ_BANDS];
    volatile int dirty;
    float current[PD_EQ_BANDS];
    PDBiquad bq[PD_EQ_BANDS];
    PDBiquadState st[2][PD_EQ_BANDS];
    double pregain;
    int any;
};

PDEq *pd_eq_create(double sample_rate) {
    PDEq *eq = calloc(1, sizeof(PDEq));
    if (!eq) return NULL;
    eq->rate = sample_rate > 0 ? sample_rate : 48000;
    eq->pregain = 1.0;
    return eq;
}

void pd_eq_set(PDEq *eq, const float *gains) {
    if (!eq || !gains) return;
    for (int i = 0; i < PD_EQ_BANDS; i++) eq->target[i] = gains[i];
    eq->dirty = 1;
}

static void pd_eq_update(PDEq *eq) {
    eq->dirty = 0;
    double maxg = 0;
    eq->any = 0;
    for (int i = 0; i < PD_EQ_BANDS; i++) {
        float g = eq->target[i];
        if (g > 12) g = 12;
        if (g < -12) g = -12;
        eq->current[i] = g;
        PDBiquad *b = &eq->bq[i];
        double f = pd_eq_freqs[i];
        if (fabs(g) < 0.05 || f >= eq->rate * 0.45) { b->active = 0; continue; }
        if (g > maxg) maxg = g;
        // RBJ peaking-filter, ca. 1 oktav bred
        double A = pow(10.0, g / 40.0);
        double w0 = 2.0 * M_PI * f / eq->rate;
        double alpha = sin(w0) / (2.0 * 1.41);
        double c = cos(w0);
        double a0 = 1.0 + alpha / A;
        b->b0 = (1.0 + alpha * A) / a0;
        b->b1 = (-2.0 * c) / a0;
        b->b2 = (1.0 - alpha * A) / a0;
        b->a1 = (-2.0 * c) / a0;
        b->a2 = (1.0 - alpha / A) / a0;
        if (!b->active) {   // nyt filter: start uden gamle tilstande
            memset(&eq->st[0][i], 0, sizeof(PDBiquadState));
            memset(&eq->st[1][i], 0, sizeof(PDBiquadState));
        }
        b->active = 1;
        eq->any = 1;
    }
    // lidt headroom ved løft, så det ikke klipper
    eq->pregain = pow(10.0, -(maxg * 0.5) / 20.0);
}

void pd_eq_process(PDEq *eq, float *buf, int frames) {
    if (!eq || !buf || frames <= 0) return;
    if (eq->dirty) pd_eq_update(eq);
    if (!eq->any) return;
    for (int ch = 0; ch < 2; ch++) {
        for (int i = 0; i < PD_EQ_BANDS; i++) {
            PDBiquad *b = &eq->bq[i];
            if (!b->active) continue;
            PDBiquadState *s = &eq->st[ch][i];
            double x1 = s->x1, x2 = s->x2, y1 = s->y1, y2 = s->y2;
            for (int n = 0; n < frames; n++) {
                double x = buf[n * 2 + ch];
                double y = b->b0 * x + b->b1 * x1 + b->b2 * x2 - b->a1 * y1 - b->a2 * y2;
                x2 = x1; x1 = x; y2 = y1; y1 = y;
                buf[n * 2 + ch] = (float)y;
            }
            s->x1 = x1; s->x2 = x2; s->y1 = y1; s->y2 = y2;
        }
    }
    if (eq->pregain < 0.999) {
        float g = (float)eq->pregain;
        for (int n = 0; n < frames * 2; n++) buf[n] *= g;
    }
}

void pd_eq_free(PDEq *eq) { free(eq); }
