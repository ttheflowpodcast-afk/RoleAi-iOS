// Only trusted, local file descriptors are opened. No script or network protocols.
#include "include/LocalAV.h"
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/channel_layout.h>
#include <libavutil/intreadwrite.h>
#include <libswresample/swresample.h>
#include <errno.h>
#include <math.h>
#include <string.h>
#include "VideoTranscode.h"

typedef struct {
    AVCodecContext *decoder;
    SwrContext *swr;
    AVFrame *frame;
    AVPacket *packet;
    int64_t cursor;
    AVChannelLayout layout;
    int sample_format;
} SpeechStream;

static int reject_nested(AVFormatContext *s, AVIOContext **p, const char *url, int flags, AVDictionary **opts) {
    return AVERROR(EACCES);
}

static int setup_pcm(SpeechStream *s, AVStream *src, AVStream *dst) {
    const AVCodec *codec = avcodec_find_decoder(src->codecpar->codec_id);
    if (!codec || !(s->decoder = avcodec_alloc_context3(codec)) ||
        avcodec_parameters_to_context(s->decoder, src->codecpar) < 0) return 0;
    s->decoder->pkt_timebase = src->time_base;
    s->decoder->thread_count = 1;
    s->decoder->max_samples = 1048576;
    if (avcodec_open2(s->decoder, codec, NULL) < 0) return 0;
    int rate = s->decoder->sample_rate;
    if (rate < 8000 || rate > 192000 || s->decoder->ch_layout.nb_channels > 16) return 0;
    dst->time_base = (AVRational){1, rate};
    dst->codecpar->codec_type = AVMEDIA_TYPE_AUDIO;
    dst->codecpar->codec_id = AV_CODEC_ID_PCM_S16LE;
    dst->codecpar->sample_rate = rate;
    dst->codecpar->bits_per_coded_sample = 16;
    dst->codecpar->block_align = 4;
    dst->codecpar->format = AV_SAMPLE_FMT_S16;
    av_channel_layout_default(&dst->codecpar->ch_layout, 2);
    s->frame = av_frame_alloc();
    s->packet = av_packet_alloc();
    return s->frame && s->packet;
}

static int pcm(SpeechStream *s, AVFormatContext *out, AVStream *src, AVStream *dst, AVPacket *input) {
    if (avcodec_send_packet(s->decoder, input) < 0) return 0;
    for (;;) {
        AVFrame *f = s->frame;
        int code = avcodec_receive_frame(s->decoder, f);
        if (code == AVERROR(EAGAIN) || code == AVERROR_EOF) return 1;
        if (code < 0 || f->sample_rate != dst->codecpar->sample_rate || f->nb_samples <= 0 ||
            f->nb_samples > 262144 || f->ch_layout.nb_channels > 16) return 0;
        if (!s->swr) {
            if (av_channel_layout_copy(&s->layout, &f->ch_layout) < 0) return 0;
            s->sample_format = f->format;
        } else if (s->sample_format != f->format || av_channel_layout_compare(&s->layout, &f->ch_layout)) {
            return 0;
        }
        if (!s->swr && (swr_alloc_set_opts2(&s->swr, &dst->codecpar->ch_layout, AV_SAMPLE_FMT_S16,
            f->sample_rate, &f->ch_layout, f->format, f->sample_rate, 0, NULL) < 0 || swr_init(s->swr) < 0)) return 0;
        AVPacket *p = s->packet;
        if (av_new_packet(p, f->nb_samples * 4) < 0) return 0;
        int samples = swr_convert(s->swr, &p->data, f->nb_samples, (const uint8_t **)f->extended_data, f->nb_samples);
        if (samples != f->nb_samples) return 0;
        if (f->pts != AV_NOPTS_VALUE) {
            int64_t t = av_rescale_q(f->pts, src->time_base, dst->time_base);
            if (t < -1920000 || t > INT64_C(192000) * 86400) return 0;
            if (!s->cursor || t > s->cursor + f->sample_rate / 100) s->cursor = t;
        }
        p->pts = p->dts = s->cursor;
        p->duration = samples;
        s->cursor += samples;
        p->stream_index = dst->index;
        if (av_interleaved_write_frame(out, p) < 0) return 0;
        av_frame_unref(f);
    }
}

int resona_remux(const char *input, const char *output, DubCallback callback, void *ctx) {
    AVFormatContext *in = avformat_alloc_context(), *out = NULL;
    AVPacket *packet = av_packet_alloc();
    AVIOContext *file = NULL;
    SpeechStream speech = {0};
    VideoTranscode convert = {0};
    AVDictionary *opts = NULL;
    int result = 4, err, seen = 0;
    if (!input || !output || !packet || !in) goto end;
    if (avio_open(&file, input, AVIO_FLAG_READ) < 0) goto end;
    in->pb = file;
    in->flags |= AVFMT_FLAG_CUSTOM_IO | AVFMT_FLAG_GENPTS;
    in->io_open = reject_nested;
    in->max_streams = 64;
    in->probesize = 4 * 1024 * 1024;
    in->max_analyze_duration = 5 * AV_TIME_BASE;
    if (avformat_open_input(&in, input, NULL, NULL) < 0 || in->nb_streams > 64) goto end;
    AVDictionary *limits[64] = {0};
    unsigned streams = in->nb_streams;
    for (unsigned i = 0; i < streams; ++i) {
        av_dict_set(&limits[i], "threads", "1", 0);
        av_dict_set(&limits[i], "max_pixels", "8847360", 0);
    }
    err = avformat_find_stream_info(in, limits);
    for (unsigned i = 0; i < streams; ++i) av_dict_free(&limits[i]);
    if (err < 0) goto end;
    int v = av_find_best_stream(in, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
    int a = av_find_best_stream(in, AVMEDIA_TYPE_AUDIO, -1, -1, NULL, 0);
    if (v < 0) { result = 2; goto end; }
    enum AVCodecID id = in->streams[v]->codecpar->codec_id;
    int copy = id == AV_CODEC_ID_H264 || id == AV_CODEC_ID_HEVC || id == AV_CODEC_ID_AV1 ||
               id == AV_CODEC_ID_PRORES || id == AV_CODEC_ID_MPEG4;
    if (avformat_alloc_output_context2(&out, NULL, id == AV_CODEC_ID_AV1 ? "mp4" : "mov", output) < 0) goto end;
    AVStream *video = avformat_new_stream(out, NULL), *audio = NULL;
    if (!video) goto end;
    if (copy) {
        if (avcodec_parameters_copy(video->codecpar, in->streams[v]->codecpar) < 0) goto end;
        video->time_base = in->streams[v]->time_base;
        video->avg_frame_rate = in->streams[v]->avg_frame_rate;
        video->codecpar->codec_tag = id == AV_CODEC_ID_HEVC ? MKTAG('h','v','c','1') : 0;
    } else if (!setup_video(&convert, in, in->streams[v], video)) { result = 2; goto end; }
    if (a >= 0) {
        AVStream *src = in->streams[a];
        audio = avformat_new_stream(out, NULL);
        if (!audio) goto end;
        if (src->codecpar->codec_id == AV_CODEC_ID_AAC || src->codecpar->codec_id == AV_CODEC_ID_ALAC) {
            if (avcodec_parameters_copy(audio->codecpar, src->codecpar) < 0) goto end;
            audio->time_base = src->time_base;
            audio->codecpar->codec_tag = 0;
        } else if (!setup_pcm(&speech, src, audio)) { result = 3; goto end; }
    }
    if (avio_open(&out->pb, output, AVIO_FLAG_WRITE) < 0 || avformat_write_header(out, &opts) < 0) goto end;
    while ((err = av_read_frame(in, packet)) >= 0) {
        int i = packet->stream_index;
        if (i == v || i == a) {
            AVStream *src = in->streams[i];
            AVStream *dst = i == v ? video : audio;
            double progress = -1;
            if (in->duration > 0 && packet->pts != AV_NOPTS_VALUE) {
                double start = in->start_time == AV_NOPTS_VALUE ? 0 : in->start_time;
                progress = (packet->pts * av_q2d(src->time_base) * AV_TIME_BASE - start) / in->duration;
            }
            if (callback && callback(progress, ctx)) { result = 1; goto end; }
            if (i == v && !copy) {
                seen = 1;
                if (!transcode_video(&convert, out, src, video, packet)) { result = 2; goto end; }
            } else if (i == a && speech.decoder) {
                if (!pcm(&speech, out, src, audio, packet)) { result = 3; goto end; }
            } else {
                if (i == v) seen = 1;
                av_packet_rescale_ts(packet, src->time_base, dst->time_base);
                packet->stream_index = dst->index;
                packet->pos = -1;
                if (av_interleaved_write_frame(out, packet) < 0) goto end;
            }
        }
        av_packet_unref(packet);
    }
    if (err != AVERROR_EOF || !seen) goto end;
    if (!copy && (!transcode_video(&convert, out, in->streams[v], video, NULL) || !convert.frames)) { result = 2; goto end; }
    if (speech.decoder && !pcm(&speech, out, in->streams[a], audio, NULL)) { result = 3; goto end; }
    if (av_write_trailer(out) == 0 && out->pb->error == 0) result = 0;
end:
    if (out) { if (out->pb && avio_closep(&out->pb) < 0) result = 4; avformat_free_context(out); }
    av_dict_free(&opts);
    dispose_video(&convert);
    av_channel_layout_uninit(&speech.layout);
    swr_free(&speech.swr);
    av_frame_free(&speech.frame);
    av_packet_free(&speech.packet);
    avcodec_free_context(&speech.decoder);
    av_packet_free(&packet);
    avformat_close_input(&in);
    avio_closep(&file);
    return result;
}
