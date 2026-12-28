#include "Timeline.h"

#include <string.h>

void MBTimelineReset(MBTimeline *timeline, int64_t target, int64_t limit) {
    memset(timeline, 0, sizeof *timeline);
    timeline->target = target;
    timeline->limit = limit;
}

static void silence(MBTimeline *timeline, int64_t from, int64_t to) {
    if (to - from > MB_TIMELINE_CAPACITY) from = to - MB_TIMELINE_CAPACITY;
    for (int64_t time = from; time < to; time++) timeline->samples[time % MB_TIMELINE_CAPACITY] = 0;
}

void MBTimelineWrite(MBTimeline *timeline, int64_t now, const int16_t *samples, size_t count) {
    const int64_t start = now + timeline->target;
    const int64_t room = timeline->limit - timeline->target;
    if ((int64_t)count > room) {
        timeline->skippedFrames += count - room;
        samples += count - room;
        count = room;
    }
    if (!timeline->started || timeline->end < now) {
        if (timeline->started) timeline->gaps++;
        silence(timeline, timeline->end, start);
        timeline->end = start;
        timeline->started = true;
    } else if (timeline->end + (int64_t)count > now + timeline->limit) {
        timeline->skippedFrames += timeline->end - start;
        timeline->end = start;
    }
    for (size_t i = 0; i < count; i++) {
        timeline->samples[(timeline->end + i) % MB_TIMELINE_CAPACITY] = samples[i] / 32768.0f;
    }
    timeline->end += count;
}

void MBTimelineRead(const MBTimeline *timeline, int64_t time, float *output, size_t count) {
    for (size_t i = 0; i < count; i++, time++) {
        const bool known = time >= 0 && time < timeline->end && time >= timeline->end - MB_TIMELINE_CAPACITY;
        output[i] = known ? timeline->samples[time % MB_TIMELINE_CAPACITY] : 0;
    }
}
