#ifndef MIC_BRIDGE_TIMELINE_H
#define MIC_BRIDGE_TIMELINE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define MB_TIMELINE_CAPACITY 48000

/// Audio placed on the virtual mic's own clock. Reading doesn't consume anything, so several apps
/// can record at once. New audio lands `target` frames ahead of now, which hides uneven delivery;
/// a backlog above `limit` is skipped so a network stall never becomes lasting delay.
typedef struct {
    float samples[MB_TIMELINE_CAPACITY];
    int64_t target;
    int64_t limit;
    int64_t end;
    bool started;
    uint64_t gaps;
    uint64_t skippedFrames;
} MBTimeline;

void MBTimelineReset(MBTimeline *timeline, int64_t target, int64_t limit);
void MBTimelineWrite(MBTimeline *timeline, int64_t now, const int16_t *samples, size_t count);
void MBTimelineRead(const MBTimeline *timeline, int64_t time, float *output, size_t count);

#endif
