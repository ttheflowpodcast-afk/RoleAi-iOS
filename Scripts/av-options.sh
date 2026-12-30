# Shared by the host smoke test and iOS arm64 build. Only local files, no playlists.
av_options=(
  --disable-everything --disable-autodetect --disable-network --disable-programs
  --disable-doc --disable-debug --disable-shared --enable-static --enable-small
  --disable-avdevice --disable-avfilter --disable-swscale --enable-pthreads
  --enable-avformat --enable-avcodec --enable-swresample --enable-protocol=file
  --enable-demuxer=mov,matroska,avi,asf,flv,mpegps,mpegts
  --enable-parser=h264,hevc,mpegaudio,aac,ac3,opus,vorbis,flac,av1,vp9
  --enable-decoder=vp8,vp9,wmv1,wmv2,wmv3,vc1,flv,h263,mpeg1video,mpeg2video,mpeg4,h264,hevc,opus,vorbis,flac,wmav1,wmav2,ac3,eac3,mp3,aac,pcm_s16le
  --enable-muxer=mov,mp4 --enable-bsf=aac_adtstoasc,extract_extradata
)
