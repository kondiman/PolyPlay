#include "polydemux.h"

#include <stdlib.h>
#include <string.h>

#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/avutil.h>
#include <libavutil/channel_layout.h>
#include <libavutil/mathematics.h>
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
    swr_free(&h->swr);
    av_channel_layout_uninit(&h->swr_in_layout);
    if (h->fmt) avformat_close_input(&h->fmt);
    free(h->abuf);
    free(h);
}
