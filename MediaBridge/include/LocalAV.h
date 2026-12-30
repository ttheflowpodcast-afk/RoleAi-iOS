#ifndef RESONA_AV_H
#define RESONA_AV_H
// Returns 0 on success, 1 for cancellation, 2 for unsupported video, 3 for
// unsupported audio and 4 for a malformed stream or storage failure.
typedef int (*DubCallback)(double, void *);
int resona_remux(const char *, const char *, DubCallback, void *);
#endif
