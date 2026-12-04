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
/// pd_read giver stadig komprimerede videopakker; dem sender man selv videre
/// med pd_decode_send / pd_decode_receive fra en separat afkode-tråd.
int pd_enable_video_decode(PDHandle *h, int threads);

/// Send en komprimeret pakke (data = NULL: filen er slut). 1 = ok, 0 = hent billeder først, <0 = fejl.
int pd_decode_send(PDHandle *h, const uint8_t *data, int size, double pts, int keyframe);

/// Hent et afkodet billede. 1 = billede (kind = PD_KIND_FRAME), 0 = intet endnu, <0 = afkoderen er tømt/fejl.
int pd_decode_receive(PDHandle *h, PDPacket *out);

/// Glem alt i afkoderen (efter spoling).
void pd_decode_flush(PDHandle *h);

/// Spring billeder over i afkoderen når den halter: 0 = ingen, 1 = ikke-reference-billeder.
void pd_set_skip(PDHandle *h, int level);

/// Kopiér seneste afkodede billede (fra pd_decode_receive) til NV12 (8-bit, bi-planar). 0 = ok.
int pd_frame_to_nv12(PDHandle *h, uint8_t *y, int ystride, uint8_t *uv, int uvstride, int width, int height);

// ---------------------------------------------------------------------------
// 16-bånds EQ (peaking-filtre) til float stereo interleaved; gains = 16 værdier i dB

typedef struct PDEq PDEq;

PDEq *pd_eq_create(double sample_rate);
/// gains: 10 værdier i dB (±12). Kan kaldes fra en anden tråd end process.
void pd_eq_set(PDEq *eq, const float *gains);
void pd_eq_process(PDEq *eq, float *interleaved_stereo, int frames);
void pd_eq_free(PDEq *eq);

#ifdef __cplusplus
}
#endif

#endif
