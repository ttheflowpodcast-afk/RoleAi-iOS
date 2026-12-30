// Private to Container.c. Stream copy is preferred. Only legacy video tracks
// enter this decoder, and only a hardware encoder is allowed on Apple devices.
typedef struct {
    AVCodecContext *decoder;
    AVCodecContext *encoder;
    AVFrame *frame;
    AVPacket *packet;
    int64_t last;
    int64_t nominal;
    int frames;
} VideoTranscode;

static void dispose_video(VideoTranscode *s) {
    avcodec_free_context(&s->decoder);
    avcodec_free_context(&s->encoder);
    av_frame_free(&s->frame);
    av_packet_free(&s->packet);
}

static int setup_video(VideoTranscode *s, AVFormatContext *input, AVStream *src, AVStream *dst) {
    const AVCodec *reader = avcodec_find_decoder(src->codecpar->codec_id);
    const AVCodec *writer = avcodec_find_encoder_by_name("h264_videotoolbox");
    int w = src->codecpar->width, h = src->codecpar->height;
    if (!reader || !writer || w < 16 || h < 16 || w > 4096 || h > 4096 ||
        w * h > 8847360 || (w % 2) || (h % 2)) return 0;
    s->decoder = avcodec_alloc_context3(reader);
    s->encoder = avcodec_alloc_context3(writer);
    s->packet = av_packet_alloc();
    s->frame = av_frame_alloc();
    if (!s->decoder || !s->encoder || !s->packet || !s->frame ||
        avcodec_parameters_to_context(s->decoder, src->codecpar) < 0) return 0;
    s->decoder->thread_count = 1;
    s->decoder->max_pixels = 8847360;
    s->decoder->pkt_timebase = src->time_base;
    if (avcodec_open2(s->decoder, reader, NULL) < 0) return 0;
    AVRational rate = av_guess_frame_rate(input, src, NULL);
    if (rate.num <= 0 || rate.den <= 0 || av_q2d(rate) > 120.0) rate = (AVRational){30, 1};
    AVCodecContext *enc = s->encoder;
    enc->width = w;
    enc->height = h;
    enc->pix_fmt = AV_PIX_FMT_YUV420P;
    enc->framerate = rate;
    enc->time_base = (AVRational){1, 60000};
    enc->bit_rate = (int64_t)fmin(90000000.0, fmax(2000000.0, w * h * av_q2d(rate) * 0.15));
    enc->gop_size = (int)ceil(2.0 * av_q2d(rate));
    enc->max_b_frames = 0;
    enc->sample_aspect_ratio = src->sample_aspect_ratio;
    enc->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
    AVDictionary *options = NULL;
    av_dict_set(&options, "allow_sw", "0", 0);
    int code = avcodec_open2(enc, writer, &options);
    av_dict_free(&options);
    if (code < 0 || avcodec_parameters_from_context(dst->codecpar, enc) < 0) return 0;
    dst->time_base = enc->time_base;
    dst->avg_frame_rate = rate;
    s->nominal = av_rescale_q(1, av_inv_q(rate), enc->time_base);
    s->last = AV_NOPTS_VALUE;
    return 1;
}

static int encode_video(VideoTranscode *s, AVFormatContext *out, AVStream *dst, AVFrame *frame) {
    if (avcodec_send_frame(s->encoder, frame) < 0) return 0;
    for (;;) {
        AVPacket *packet = s->packet;
        int code = avcodec_receive_packet(s->encoder, packet);
        if (code == AVERROR_EOF || code == AVERROR(EAGAIN)) return 1;
        if (code < 0) return 0;
        if (packet->duration <= 0) packet->duration = s->nominal;
        av_packet_rescale_ts(packet, s->encoder->time_base, dst->time_base);
        packet->stream_index = dst->index;
        if (av_interleaved_write_frame(out, packet) < 0) return 0;
        s->frames++;
    }
}

static int transcode_video(VideoTranscode *s, AVFormatContext *out, AVStream *src, AVStream *dst, AVPacket *input) {
    if (avcodec_send_packet(s->decoder, input) < 0) return 0;
    for (;;) {
        AVFrame *frame = s->frame;
        int code = avcodec_receive_frame(s->decoder, frame);
        if (code == AVERROR_EOF) return encode_video(s, out, dst, NULL);
        if (code == AVERROR(EAGAIN)) return input != NULL;
        if (code < 0 || frame->format != s->encoder->pix_fmt ||
            frame->width != s->encoder->width || frame->height != s->encoder->height) return 0;
        int64_t pts = frame->best_effort_timestamp;
        if (pts != AV_NOPTS_VALUE) pts = av_rescale_q(pts, src->time_base, s->encoder->time_base);
        if (pts == AV_NOPTS_VALUE || pts <= s->last) pts = s->last == AV_NOPTS_VALUE ? 0 : s->last + s->nominal;
        if (pts < -600000 || pts > 60000LL * 86400) return 0;
        s->last = frame->pts = pts;
        frame->duration = s->nominal;
        frame->pict_type = AV_PICTURE_TYPE_NONE;
        if (!encode_video(s, out, dst, frame)) return 0;
        av_frame_unref(frame);
    }
}
