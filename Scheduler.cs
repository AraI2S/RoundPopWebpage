using System;
using System.Collections.Generic;

namespace RoundCheckWebpage {
    // Pure scheduling logic: no Windows dependency, no browser, no timers.
    public sealed class PageSpec {
        public string Url { get; private set; }
        public int Minutes { get; private set; }
        public PageSpec(string url, int minutes) {
            if (minutes < 0 || minutes > 43200) throw new ArgumentOutOfRangeException("minutes");
            Url = url ?? ""; Minutes = minutes;
        }
    }
    public sealed class PageState {
        public PageSpec Spec { get; private set; }
        public long DueMs { get; internal set; }
        internal PageState(PageSpec spec, long due) { Spec = spec; DueMs = due; }
    }
    public sealed class Scheduler {
        private readonly List<PageState> pages = new List<PageState>();
        public PageState[] Pages { get { return pages.ToArray(); } }
        public int EnabledCount { get { return pages.FindAll(p => p.Spec.Minutes > 0).Count; } }
        public Scheduler(PageSpec[] specs, long now, bool immediate, Scheduler previous) {
            // URL + occurrence number identifies a row. Reorder unique URLs freely.
            var old = new Dictionary<string, Queue<PageState>>(StringComparer.Ordinal);
            if (previous != null) foreach (var p in previous.pages) {
                Queue<PageState> q;
                if (!old.TryGetValue(p.Spec.Url, out q)) {
                    q = new Queue<PageState>(); old.Add(p.Spec.Url, q);
                }
                q.Enqueue(p);
            }
            foreach (var spec in specs) {
                Queue<PageState> q; PageState match = null;
                if (old.TryGetValue(spec.Url, out q) && q.Count > 0) match = q.Dequeue();
                long due = spec.Minutes == 0 ? long.MaxValue :
                    match != null && match.Spec.Minutes == spec.Minutes ? match.DueMs :
                    immediate ? now : now + spec.Minutes * 60000L;
                pages.Add(new PageState(spec, due));
            }
        }
        public int DueCount(long now) {
            return pages.FindAll(p => p.Spec.Minutes > 0 && p.DueMs <= now).Count;
        }
        public PageState[] Select(long now, bool active, bool paused, bool manual) {
            if (!manual && (!active || paused)) return new PageState[0];
            return pages.FindAll(p => p.Spec.Minutes > 0 && (manual || p.DueMs <= now)).ToArray();
        }
        public void Complete(PageState page, long now) {
            // A dispatch attempt consumes exactly one due occurrence, even on shell failure.
            if (page.Spec.Minutes > 0) page.DueMs = now + page.Spec.Minutes * 60000L;
        }
        public void Reset(long now) {
            foreach (var p in pages) Complete(p, now);
        }
    }

    // Pure input-age tracker, separate from the Windows calls for reproducible tests.
    public sealed class ActivityTracker {
        private bool initialized, waitForInput;
        private uint lastTick;
        private long lastNow, lastAwake, idleAge;
        public long IdleMs { get { return idleAge; } }
        public bool WaitingAfterSleep { get { return waitForInput; } }
        public bool Observe(long now, long awake, uint inputTick, int idleMinutes) {
            uint age = unchecked((uint)now - inputTick);
            // A slightly future input timestamp can result from an API race or injected input.
            // Treat it conservatively as unknown until a coherent sample is available.
            bool validAge = age < 0x80000000U;
            if (!initialized) {
                idleAge = validAge ? age : long.MaxValue;
            } else {
                long elapsed = Math.Max(0L, now - lastNow);
                bool changed = inputTick != lastTick;
                long awakeElapsed = Math.Max(0L, awake - lastAwake);
                bool slept = elapsed - awakeElapsed > 1000L;
                // A changed timestamp may belong to the last input just BEFORE sleep.
                // Only accept it on this sample if its age is consistent with waking activity.
                if (slept) waitForInput = !(changed && validAge && age <= awakeElapsed + 250L);
                else if (changed && validAge) waitForInput = false;
                if (changed) idleAge = validAge ? age : long.MaxValue;
                else if (idleAge != long.MaxValue) {
                    // Preserve age across 32-bit input tick rollover, even after many weeks.
                    idleAge = Math.Max(idleAge + elapsed, validAge ? (long)age : 0L);
                    // A previously future timestamp has become coherent without a new event.
                } else if (validAge && age < 1000U) idleAge = age;
            }
            initialized = true; lastTick = inputTick; lastNow = now; lastAwake = awake;
            return validAge && !waitForInput && (idleMinutes == 0 || idleAge < idleMinutes * 60000L);
        }
    }
}
