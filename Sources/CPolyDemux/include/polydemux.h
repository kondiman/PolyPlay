// polydemux: en lille C-indpakning om FFmpeg.
// Åbner en mkv-fil, giver videopakker (H.264/HEVC, til Macens hardware-afkoder)
// og afkodet lyd som 32-bit float stereo (interleaved).
#ifndef POLYDEMUX_H
#define POLYDEMUX_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct PDHandle PDHandle;

enum {
    PD_VIDEO_NONE = 0,
    PD_VIDEO_H264 = 1,
    PD_VIDEO_HEVC = 2,
    PD_VIDEO_UNSUPPORTED = -1
};

enum {
    PD_KIND_NONE = 0,
    PD_KIND_VIDEO = 1,      // komprimeret videopakke
    PD_KIND_AUDIO = 2,      // afkodet lyd
    PD_KIND_FRAME = 3       // afkodet billede (kun efter pd_enable_video_decode)
};

typedef struct {
    int video_codec;            // PD_VIDEO_*
    int width;
    int height;
    double display_aspect;      // bredde / højde inkl. pixel-aspekt
    const uint8_t *extradata;   // avcC / hvcC
    int extradata_size;
    double duration;            // sekunder (0 hvis ukendt)
    int has_audio;
    int audio_channels;         // kildens kanaler (fx 6 for 5.1)
    int sample_rate;            // lyden ud: denne rate, 2 kanaler float
    char video_codec_name[32];
    char audio_codec_name[32];
} PDInfo;

typedef struct {
    int kind;                   // PD_KIND_*
    const uint8_t *data;        // video: pakkens bytes · lyd: float32 stereo interleaved
    int size;                   // bytes
    int frames;                 // lyd: antal sample-frames
    double pts;                 // sekunder
    int keyframe;               // video
    int width;                  // afkodet billede
    int height;
} PDPacket;

/// Åbn en fil. Returnerer NULL ved fejl.
PDHandle *pd_open(const char *path, PDInfo *info);

/// Læs næste pakke. 1 = ok, 0 = slut på filen, <0 = fejl.
/// data er gyldig indtil næste kald.
int pd_read(PDHandle *h, PDPacket *out);

/// Hop til et tidspunkt (lander på nærmeste keyframe før).
int pd_seek(PDHandle *h, double seconds);

void pd_close(PDHandle *h);

/// Afkod billedet med FFmpeg i stedet (når Macen ikke har hardware til formatet).
/// threads = antal tråde (0 = automatisk). 0 = ok.
int pd_enable_video_decode(PDHandle *h, int threads);

/// Spring billeder over i afkoderen når den halter: 0 = ingen, 1 = ikke-reference-billeder.
void pd_set_skip(PDHandle *h, int level);

/// Kopiér seneste afkodede billede (PD_KIND_FRAME) til NV12 (8-bit, bi-planar). 0 = ok.
int pd_frame_to_nv12(PDHandle *h, uint8_t *y, int ystride, uint8_t *uv, int uvstride, int width, int height);

#ifdef __cplusplus
}
#endif

#endif
