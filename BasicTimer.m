#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <ServiceManagement/ServiceManagement.h>
#include <malloc/malloc.h>
#include <ctype.h>
#include <fcntl.h>
#include <math.h>
#include <spawn.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static const char kReleasesLatestURL[] = "https://github.com/mustafasahin0/BasicTimer/releases/latest";
static const char kReleaseTagPrefix[]  = "https://github.com/mustafasahin0/BasicTimer/releases/tag/";

// Sleep-aware monotonic clock (keeps advancing while Mac lid is closed / asleep)
static double monotonic_now_seconds(void) {
    return (double)clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1e9;
}

// Wall-clock epoch seconds (survives app restarts and reboots)
static double realtime_now_seconds(void) {
    return (double)clock_gettime_nsec_np(CLOCK_REALTIME) / 1e9;
}

// -----------------------------------------------------------------------------
// Pure C out-of-process update check (zero CFNetwork/NSURLSession in RAM)
// -----------------------------------------------------------------------------

static BOOL parse_semver(const char *s, int *maj, int *min, int *pat) {
    if (!s) return NO;
    if (*s == 'v' || *s == 'V') s++;
    char *e1 = NULL, *e2 = NULL, *e3 = NULL;
    long a = strtol(s, &e1, 10);
    if (e1 == s || *e1 != '.' || a < 0 || a > 999) return NO;
    long b = strtol(e1 + 1, &e2, 10);
    if (e2 == e1 + 1 || b < 0 || b > 999) return NO;
    long c = 0;
    if (*e2 == '.') {
        c = strtol(e2 + 1, &e3, 10);
        if (e3 == e2 + 1 || (*e3 != '\0' && *e3 != '\r' && *e3 != '\n') || c < 0 || c > 999) return NO;
    } else if (*e2 != '\0' && *e2 != '\r' && *e2 != '\n') {
        return NO;
    }
    *maj = (int)a; *min = (int)b; *pat = (int)c;
    return YES;
}

static BOOL is_version_newer(const char *candidate, const char *current) {
    int c1 = 0, c2 = 0, c3 = 0, r1 = 0, r2 = 0, r3 = 0;
    if (!parse_semver(candidate, &c1, &c2, &c3) || !parse_semver(current, &r1, &r2, &r3)) return NO;
    if (c1 != r1) return c1 > r1;
    if (c2 != r2) return c2 > r2;
    return c3 > r3;
}

static BOOL extract_github_release_tag(const char *headers, char outTag[16]) {
    if (!headers) return NO;
    const size_t prefixLen = sizeof(kReleaseTagPrefix) - 1;
    const char *p = headers;
    while (*p) {
        const char *lineEnd = strchr(p, '\n');
        size_t lineLen = lineEnd ? (size_t)(lineEnd - p) : strlen(p);
        if (lineLen > 9 && strncasecmp(p, "location:", 9) == 0) {
            const char *v = p + 9;
            const char *limit = p + lineLen;
            while (v < limit && (*v == ' ' || *v == '\t')) v++;
            if ((size_t)(limit - v) > prefixLen && strncmp(v, kReleaseTagPrefix, prefixLen) == 0) {
                const char *tagStart = v + prefixLen;
                size_t tagLen = 0;
                while (tagStart + tagLen < limit) {
                    char ch = tagStart[tagLen];
                    if (ch == '\r' || ch == '\n' || ch == ' ' || ch == '?' || ch == '#' || ch == '/') break;
                    tagLen++;
                }
                if (tagLen > 0 && tagLen < 16) {
                    char tmp[16];
                    memcpy(tmp, tagStart, tagLen);
                    tmp[tagLen] = '\0';
                    int a = 0, b = 0, c = 0;
                    if (parse_semver(tmp, &a, &b, &c)) {
                        snprintf(outTag, 16, "v%d.%d.%d", a, b, c);
                        return YES;
                    }
                }
            }
        }
        if (!lineEnd) break;
        p = lineEnd + 1;
    }
    return NO;
}

static BOOL fetch_latest_version_sync(char outTag[16]) {
    int fds[2];
    if (pipe(fds) != 0) return NO;

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_adddup2(&actions, fds[1], STDOUT_FILENO);
    posix_spawn_file_actions_addclose(&actions, fds[0]);
    posix_spawn_file_actions_addclose(&actions, fds[1]);

    char *const argv[] = {
        (char *)"curl",
        (char *)"--proto", (char *)"=https",
        (char *)"--max-redirs", (char *)"0",
        (char *)"--connect-timeout", (char *)"4",
        (char *)"--max-time", (char *)"6",
        (char *)"-sI",
        (char *)kReleasesLatestURL,
        NULL
    };

    pid_t pid = 0;
    int rc = posix_spawn(&pid, "/usr/bin/curl", &actions, NULL, argv, NULL);
    posix_spawn_file_actions_destroy(&actions);
    close(fds[1]);

    if (rc != 0) {
        close(fds[0]);
        return NO;
    }

    char buf[2048];
    size_t total = 0;
    while (total < sizeof(buf) - 1) {
        ssize_t n = read(fds[0], buf + total, sizeof(buf) - 1 - total);
        if (n <= 0) break;
        total += (size_t)n;
    }
    buf[total] = '\0';
    close(fds[0]);

    int status = 0;
    waitpid(pid, &status, 0);
    return extract_github_release_tag(buf, outTag);
}

// -----------------------------------------------------------------------------
// Pure C time parsing & adaptive formatting (zero ObjC heap allocations)
// -----------------------------------------------------------------------------

static const char kGlyphChars[] = "0123456789:mh";
enum { kGlyphCount = 13, kMaxDisplayGlyphs = 6 };
static const int kMaxTimerSeconds = 99 * 3600 + 59 * 60 + 59; // 359,999s
static const char kDefaultPlaceholder[] = "5m, 1h30, @14:30";
static const int kPresetCount = 4;
static const int kDefaultPresetSeconds[4] = { 300, 900, 1500, 3000 };

typedef NS_ENUM(int, TimerVisualState) {
    TimerVisualStateIdle = 0,
    TimerVisualStateRunning = 1,
    TimerVisualStatePaused = 2,
    TimerVisualStateFinished = 3,
};

typedef NS_ENUM(int, UpdateCheckState) {
    UpdateCheckStateIdle = 0,
    UpdateCheckStateChecking = 1,
    UpdateCheckStateUpToDate = 2,
    UpdateCheckStateAvailable = 3,
    UpdateCheckStateOffline = 4,
};

typedef NS_ENUM(int, BasicTimerURLAction) {
    BTURLActionNone = 0,
    BTURLActionStart = 1,
    BTURLActionAdjust = 2,
    BTURLActionPause = 3,
    BTURLActionResume = 4,
    BTURLActionToggle = 5,
    BTURLActionReset = 6,
    BTURLActionOpen = 7,
};

typedef NS_ENUM(int, LaunchAtLoginState) {
    LaunchAtLoginStateUnavailable = 0,
    LaunchAtLoginStateDisabled = 1,
    LaunchAtLoginStateEnabled = 2,
    LaunchAtLoginStateRequiresApproval = 3,
};

static LaunchAtLoginState launch_login_state_from_sm_status(BOOL isAppBundle, int smStatus) {
    if (!isAppBundle) return LaunchAtLoginStateUnavailable;
    if (@available(macOS 13.0, *)) {
        if (smStatus == (int)SMAppServiceStatusEnabled) {
            return LaunchAtLoginStateEnabled;
        }
        if (smStatus == (int)SMAppServiceStatusRequiresApproval) {
            return LaunchAtLoginStateRequiresApproval;
        }
        return LaunchAtLoginStateDisabled;
    }
    return LaunchAtLoginStateUnavailable;
}

static const char *launch_login_hover_hint(LaunchAtLoginState state) {
    switch (state) {
        case LaunchAtLoginStateEnabled:
            return "Starts at macOS login \xC2\xB7 L to toggle";
        case LaunchAtLoginStateDisabled:
            return "Start at macOS login \xC2\xB7 L to toggle";
        case LaunchAtLoginStateRequiresApproval:
            return "Approve in Settings \xE2\x86\x92 Login Items";
        case LaunchAtLoginStateUnavailable:
        default:
            return "Requires BasicTimer.app bundle";
    }
}

static int glyph_index_for_char(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c == ':') return 10;
    if (c == 'm') return 11;
    if (c == 'h') return 12;
    return -1;
}

static BOOL parse_trimmed_nonneg_double(const char *s, double *out) {
    if (!s || !out) return NO;
    while (*s && isspace((unsigned char)*s)) s++;
    if (*s == '\0') return NO;
    char *end = NULL;
    double v = strtod(s, &end);
    if (end == s || !isfinite(v) || v < 0.0) return NO;
    while (*end && isspace((unsigned char)*end)) end++;
    if (*end != '\0') return NO;
    *out = v;
    return YES;
}

static int parse_time_seconds(const char *raw) {
    if (!raw) return 0;
    while (*raw && isspace((unsigned char)*raw)) raw++;
    size_t len = strlen(raw);
    while (len > 0 && isspace((unsigned char)raw[len - 1])) len--;
    if (len == 0 || len >= 64) return 0;

    char buf[64];
    for (size_t i = 0; i < len; i++) {
        char c = (char)tolower((unsigned char)raw[i]);
        // Whitelist strictly valid timer chars (blocks hex 0x, exponents 1e5, nan, inf, signs)
        if (!((c >= '0' && c <= '9') || c == ':' || c == '.' || c == ' ' || c == '\t' ||
              c == 'h' || c == 'm' || c == 's')) {
            return 0;
        }
        buf[i] = c;
    }
    buf[len] = '\0';

    double total = 0.0;
    char *colon1 = strchr(buf, ':');
    if (colon1) {
        char *colon2 = strchr(colon1 + 1, ':');
        if (!colon2) {
            *colon1 = '\0';
            double m = 0.0, s = 0.0;
            if (!parse_trimmed_nonneg_double(buf, &m) ||
                !parse_trimmed_nonneg_double(colon1 + 1, &s)) return 0;
            total = m * 60.0 + s;
        } else {
            if (strchr(colon2 + 1, ':')) return 0;
            *colon1 = '\0';
            *colon2 = '\0';
            double h = 0.0, m = 0.0, s = 0.0;
            if (!parse_trimmed_nonneg_double(buf, &h) ||
                !parse_trimmed_nonneg_double(colon1 + 1, &m) ||
                !parse_trimmed_nonneg_double(colon2 + 1, &s)) return 0;
            total = h * 3600.0 + m * 60.0 + s;
        }
    } else {
        // Plain number with no unit defaults to minutes ("5" -> 300s, "0.5" -> 30s)
        char *plainEnd = NULL;
        double plainVal = strtod(buf, &plainEnd);
        if (plainEnd != buf && *plainEnd == '\0') {
            if (!isfinite(plainVal) || plainVal <= 0.0) return 0;
            total = plainVal * 60.0;
        } else {
            // Single or compound unit tokens ("45s", "1h30m", "1h30", "1m30", "2h15m30s")
            const char *p = buf;
            unsigned seenMask = 0;
            char lastUnit = '\0';
            while (*p) {
                while (*p && isspace((unsigned char)*p)) p++;
                if (*p == '\0') break;
                char *end = NULL;
                double v = strtod(p, &end);
                if (end == p || !isfinite(v) || v < 0.0) return 0;
                while (*end && isspace((unsigned char)*end)) end++;
                char unit = *end;
                double mult = 0.0;
                unsigned bit = 0;
                if (unit == 'h') { mult = 3600.0; bit = 1; }
                else if (unit == 'm') { mult = 60.0; bit = 2; }
                else if (unit == 's') { mult = 1.0; bit = 4; }
                else if (unit == '\0' && seenMask != 0) {
                    if (lastUnit == 'h' && !(seenMask & 2)) {
                        mult = 60.0; bit = 2;
                    } else if (lastUnit == 'm' && !(seenMask & 4)) {
                        mult = 1.0; bit = 4;
                    } else {
                        return 0;
                    }
                    seenMask |= bit;
                    total += v * mult;
                    break;
                } else {
                    return 0;
                }
                if (seenMask & bit) return 0;
                seenMask |= bit;
                lastUnit = unit;
                total += v * mult;
                p = end + 1;
            }
            if (seenMask == 0 || !isfinite(total) || total <= 0.0) return 0;
        }
    }

    if (!isfinite(total) || total <= 0.0 || total > (double)kMaxTimerSeconds + 0.49) return 0;
    long long rounded = llround(total);
    if (rounded < 1 || rounded > kMaxTimerSeconds) return 0;
    return (int)rounded;
}

// Parses target clock time ("@14:30", "@2:30pm", "@9", "@14:30:15") relative to (nowHour, nowMin, nowSec).
// Rolls to tomorrow (+86400s) when the target time has already passed today.
static int parse_target_time_seconds(const char *raw, int nowHour, int nowMin, int nowSec) {
    if (!raw) return 0;
    if (nowHour < 0 || nowHour > 23 || nowMin < 0 || nowMin > 59 || nowSec < 0 || nowSec > 59) return 0;

    const char *p = raw;
    while (*p && isspace((unsigned char)*p)) p++;
    if (*p == '@') p++;
    while (*p && isspace((unsigned char)*p)) p++;
    if (*p < '0' || *p > '9') return 0;

    const char *hStart = p;
    char *end = NULL;
    long h = strtol(p, &end, 10);
    if (end == hStart || (end - hStart) > 2 || h < 0 || h > 23) return 0;
    p = end;

    long m = 0, s = 0;
    if (*p == ':') {
        p++;
        const char *mStart = p;
        if (*p < '0' || *p > '9') return 0;
        m = strtol(p, &end, 10);
        if ((end - mStart) != 2 || m < 0 || m > 59) return 0;
        p = end;
        if (*p == ':') {
            p++;
            const char *sStart = p;
            if (*p < '0' || *p > '9') return 0;
            s = strtol(p, &end, 10);
            if ((end - sStart) != 2 || s < 0 || s > 59) return 0;
            p = end;
        }
    }

    while (*p && isspace((unsigned char)*p)) p++;
    BOOL isAM = NO, isPM = NO;
    if (*p != '\0') {
        char c0 = (char)tolower((unsigned char)p[0]);
        char c1 = (char)tolower((unsigned char)p[1]);
        if ((c0 == 'a' || c0 == 'p') && c1 == 'm') {
            isAM = (c0 == 'a');
            isPM = (c0 == 'p');
            p += 2;
            while (*p && isspace((unsigned char)*p)) p++;
            if (*p != '\0') return 0;
        } else {
            return 0;
        }
    }

    if (isAM || isPM) {
        if (h < 1 || h > 12) return 0;
        if (isAM) {
            h = (h == 12) ? 0 : h;
        } else {
            h = (h == 12) ? 12 : (h + 12);
        }
    }

    int targetSec = (int)(h * 3600 + m * 60 + s);
    int nowTotal  = nowHour * 3600 + nowMin * 60 + nowSec;
    int delta = targetSec - nowTotal;
    if (delta <= 0) delta += 86400;
    return delta;
}

static int parse_target_time_now(const char *raw) {
    time_t nowT = time(NULL);
    struct tm lt;
    if (!localtime_r(&nowT, &lt)) return 0;
    return parse_target_time_seconds(raw, lt.tm_hour, lt.tm_min, lt.tm_sec);
}

static void format_timer_state_csv(int state, double endEpoch, double totalDur,
                                   double pausedRem, int lastDur, char out[128]) {
    snprintf(out, 128, "%d,%.3f,%.3f,%.3f,%d", state, endEpoch, totalDur, pausedRem, lastDur);
}

static BOOL parse_timer_state_csv(const char *csv, int *outState, double *outEndEpoch,
                                  double *outTotalDur, double *outPausedRem, int *outLastDur) {
    if (outState) *outState = 0;
    if (outEndEpoch) *outEndEpoch = 0.0;
    if (outTotalDur) *outTotalDur = 0.0;
    if (outPausedRem) *outPausedRem = 0.0;
    if (outLastDur) *outLastDur = 0;
    if (!csv || !csv[0]) return NO;

    const char *p = csv;
    char *end = NULL;

    long st = strtol(p, &end, 10);
    if (end == p || *end != ',' || st < 0 || st > 3) return NO;
    p = end + 1;

    double ep = strtod(p, &end);
    if (end == p || *end != ',' || !isfinite(ep) || ep < 0.0) return NO;
    p = end + 1;

    double td = strtod(p, &end);
    if (end == p || *end != ',' || !isfinite(td) || td < 0.0 || td > (double)kMaxTimerSeconds) return NO;
    p = end + 1;

    double pr = strtod(p, &end);
    if (end == p || *end != ',' || !isfinite(pr) || pr < 0.0 || pr > (double)kMaxTimerSeconds) return NO;
    p = end + 1;

    long ld = strtol(p, &end, 10);
    if (end == p || *end != '\0' || ld < 0 || ld > kMaxTimerSeconds) return NO;

    if (outState) *outState = (int)st;
    if (outEndEpoch) *outEndEpoch = ep;
    if (outTotalDur) *outTotalDur = td;
    if (outPausedRem) *outPausedRem = pr;
    if (outLastDur) *outLastDur = (int)ld;
    return YES;
}

static void format_preset_label(int sec, char out[8]) {
    if (sec <= 0) {
        strlcpy(out, "0s", 8);
        return;
    }
    if (sec < 60) {
        snprintf(out, 8, "%ds", sec);
        return;
    }
    if (sec % 3600 == 0) {
        int h = sec / 3600;
        if (h > 99) h = 99;
        snprintf(out, 8, "%dh", h);
        return;
    }
    if (sec < 3600) {
        if (sec % 60 == 0) {
            snprintf(out, 8, "%dm", sec / 60);
        } else {
            snprintf(out, 8, "%d:%02d", sec / 60, sec % 60);
        }
        return;
    }
    int h = sec / 3600;
    int m = (sec % 3600 + 30) / 60;
    if (m == 60) { h++; m = 0; }
    if (h > 99) h = 99;
    if (m == 0 || h >= 10) {
        snprintf(out, 8, "%dh", h);
    } else {
        snprintf(out, 8, "%dh%02dm", h, m);
    }
}

static BOOL parse_presets_csv(const char *csv, int outSec[4]) {
    for (int i = 0; i < kPresetCount; i++) outSec[i] = kDefaultPresetSeconds[i];
    if (!csv || !csv[0]) return NO;

    int parsed[4] = {0, 0, 0, 0};
    const char *p = csv;
    for (int i = 0; i < kPresetCount; i++) {
        if (*p < '0' || *p > '9') return NO;
        char *end = NULL;
        long v = strtol(p, &end, 10);
        if (end == p || v < 1 || v > kMaxTimerSeconds) return NO;
        parsed[i] = (int)v;
        if (i < kPresetCount - 1) {
            if (*end != ',') return NO;
            p = end + 1;
        } else {
            if (*end != '\0') return NO;
        }
    }
    for (int i = 0; i < kPresetCount; i++) outSec[i] = parsed[i];
    return YES;
}

static void format_presets_csv(const int sec[4], char out[64]) {
    snprintf(out, 64, "%d,%d,%d,%d", sec[0], sec[1], sec[2], sec[3]);
}

static CGFloat status_width_for_text(const char *text, int len) {
    if (len >= 6) return 64.0;
    if (len == 5 && text && text[1] == 'h') return 56.0;
    return 48.0;
}

// Formats remaining seconds into ASCII buffer & returns length (<= 6 for <100h).
// > 60s: minute granularity ("5m", "1h30m"); <= 60s: second granularity ("01:00", "00:45", "00:00").
static int format_adaptive_time(int remSec, char out[8]) {
    if (remSec <= 0) {
        memcpy(out, "00:00", 6);
        return 5;
    }
    if (remSec <= 60) {
        int m = remSec / 60;
        int s = remSec % 60;
        out[0] = (char)('0' + (m / 10));
        out[1] = (char)('0' + (m % 10));
        out[2] = ':';
        out[3] = (char)('0' + (s / 10));
        out[4] = (char)('0' + (s % 10));
        out[5] = '\0';
        return 5;
    }
    int mins = (remSec - 1) / 60;
    if (mins >= 60) {
        int h = mins / 60;
        int m = mins % 60;
        if (h > 99) h = 99;
        return snprintf(out, 8, "%dh%02dm", h, m);
    }
    return snprintf(out, 8, "%dm", mins);
}

// Formats exact remaining time for popover peek ("24:17 left", "1:05:12 paused").
static void format_exact_peek(int remSec, const char *suffix, char out[32]) {
    if (remSec < 0) remSec = 0;
    int h = remSec / 3600;
    int m = (remSec % 3600) / 60;
    int s = remSec % 60;
    if (h > 0) {
        snprintf(out, 32, "%d:%02d:%02d %s", h, m, s, suffix);
    } else {
        snprintf(out, 32, "%02d:%02d %s", m, s, suffix);
    }
}

static void format_human_duration(int sec, char out[24]) {
    if (sec <= 0) {
        strlcpy(out, "0s", 24);
        return;
    }
    if (sec < 60) {
        snprintf(out, 24, "%ds", sec);
        return;
    }
    if (sec < 3600) {
        int m = sec / 60;
        int s = sec % 60;
        if (s == 0) snprintf(out, 24, "%dm", m);
        else snprintf(out, 24, "%dm %ds", m, s);
        return;
    }
    int h = sec / 3600;
    int m = (sec % 3600) / 60;
    int s = sec % 60;
    if (s > 0) snprintf(out, 24, "%dh %dm %ds", h, m, s);
    else if (m > 0) snprintf(out, 24, "%dh %dm", h, m);
    else snprintf(out, 24, "%dh", h);
}

static BOOL format_input_preview(const char *buf,
                                 int timerState,
                                 int curRemSec,
                                 BOOL editingPreset,
                                 int nowHour,
                                 int nowMin,
                                 int nowSec,
                                 char out[64]) {
    if (!out) return NO;
    out[0] = '\0';
    if (!buf || !buf[0]) return NO;

    if (editingPreset) {
        int sec = parse_time_seconds(buf);
        if (sec <= 0) return NO;
        char dur[24];
        format_human_duration(sec, dur);
        snprintf(out, 64, "Save %s \xC2\xB7 Enter / Esc", dur);
        return YES;
    }

    if (buf[0] == '@') {
        int delta = parse_target_time_seconds(buf, nowHour, nowMin, nowSec);
        if (delta <= 0) return NO;
        int nowTotal = nowHour * 3600 + nowMin * 60 + nowSec;
        BOOL tomorrow = (nowTotal + delta >= 86400);
        char dur[24];
        format_human_duration(delta, dur);
        if (tomorrow) {
            snprintf(out, 64, "Starts %s (tomorrow)", dur);
        } else {
            snprintf(out, 64, "Starts %s countdown", dur);
        }
        return YES;
    }

    if (buf[0] == '+' || buf[0] == '-') {
        int sign = (buf[0] == '-') ? -1 : 1;
        int delta = parse_time_seconds(buf + 1);
        if (delta <= 0) return NO;
        if (timerState == TimerVisualStateRunning || timerState == TimerVisualStatePaused) {
            long long nextSec = (long long)curRemSec + (long long)sign * (long long)delta;
            if (nextSec <= 0) {
                strlcpy(out, "\xE2\x86\x92 Finishes immediately", 64);
                return YES;
            }
            if (nextSec > kMaxTimerSeconds) nextSec = kMaxTimerSeconds;
            char peek[32];
            format_exact_peek((int)nextSec,
                              (timerState == TimerVisualStatePaused) ? "paused" : "left",
                              peek);
            snprintf(out, 64, "\xE2\x86\x92 %s", peek);
            return YES;
        }
        if (sign > 0) {
            char dur[24];
            format_human_duration(delta, dur);
            snprintf(out, 64, "Starts %s", dur);
            return YES;
        }
        strlcpy(out, "No active timer to trim", 64);
        return YES;
    }

    int sec = parse_time_seconds(buf);
    if (sec <= 0) return NO;
    char dur[24];
    format_human_duration(sec, dur);
    snprintf(out, 64, "Starts %s", dur);
    return YES;
}

static int sanitize_pasted_input(const char *raw, BOOL editingPreset, char out[16]) {
    if (!out) return 0;
    out[0] = '\0';
    if (!raw) return 0;

    const char *p = raw;
    while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n') p++;
    if (*p == '\0') return 0;

    const char *end = p;
    while (*end && *end != '\r' && *end != '\n') end++;
    while (end > p && (end[-1] == ' ' || end[-1] == '\t')) end--;
    if (end == p || (size_t)(end - p) > 15) return 0;

    BOOL isTarget = (!editingPreset && *p == '@');
    BOOL isSigned = (!editingPreset && (*p == '+' || *p == '-'));

    int len = 0;
    for (const char *q = p; q < end; q++) {
        unsigned char uc = (unsigned char)*q;
        if (uc > 127) return 0;
        char c = (char)tolower(uc);
        BOOL allow = NO;
        if (q == p && (isTarget || isSigned)) {
            allow = YES;
        } else if (isTarget) {
            allow = ((c >= '0' && c <= '9') || c == ':' || c == ' ' ||
                     c == 'a' || c == 'p' || c == 'm');
        } else {
            allow = ((c >= '0' && c <= '9') || c == ':' || c == '.' || c == ' ' ||
                     c == 's' || c == 'm' || c == 'h');
        }
        if (!allow) return 0;
        out[len++] = c;
    }
    out[len] = '\0';
    return len;
}

static int hex_nibble(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
    if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
    return -1;
}

static BOOL percent_decode_strict(const char *src, size_t srcLen, char *dst, size_t dstCap) {
    if (!src || !dst || dstCap == 0) return NO;
    size_t outLen = 0;
    for (size_t i = 0; i < srcLen; i++) {
        unsigned char ch = (unsigned char)src[i];
        if (ch == '%') {
            if (i + 2 >= srcLen) return NO;
            int hi = hex_nibble(src[i + 1]);
            int lo = hex_nibble(src[i + 2]);
            if (hi < 0 || lo < 0) return NO;
            ch = (unsigned char)((hi << 4) | lo);
            i += 2;
        }
        if (ch < 0x20 || ch >= 0x7F) return NO;
        if (outLen + 1 >= dstCap) return NO;
        dst[outLen++] = (char)ch;
    }
    dst[outLen] = '\0';
    return YES;
}

static BOOL extract_query_param(const char *query, size_t queryLen,
                                const char *key, char *out, size_t outCap) {
    if (!query || queryLen == 0 || !key || !out || outCap == 0) return NO;
    size_t keyLen = strlen(key);
    const char *p = query;
    const char *end = query + queryLen;
    while (p < end) {
        const char *amp = memchr(p, '&', (size_t)(end - p));
        const char *segEnd = amp ? amp : end;
        const char *eq = memchr(p, '=', (size_t)(segEnd - p));
        if (eq && (size_t)(eq - p) == keyLen && strncasecmp(p, key, keyLen) == 0) {
            const char *valStart = eq + 1;
            return percent_decode_strict(valStart, (size_t)(segEnd - valStart), out, outCap);
        }
        if (!amp) break;
        p = amp + 1;
    }
    return NO;
}

static BOOL parse_url_command(const char *urlStr,
                              int nowHour, int nowMin, int nowSec,
                              BasicTimerURLAction *outAction,
                              int *outValue) {
    if (outAction) *outAction = BTURLActionNone;
    if (outValue) *outValue = 0;
    if (!urlStr) return NO;

    while (*urlStr && isspace((unsigned char)*urlStr)) urlStr++;
    if (strncasecmp(urlStr, "basictimer://", 13) != 0) return NO;

    const char *rest = urlStr + 13;
    while (*rest == '/') rest++;
    if (*rest == '\0') return NO;

    const char *hash = strchr(rest, '#');
    const char *limit = hash ? hash : (rest + strlen(rest));
    while (limit > rest && isspace((unsigned char)limit[-1])) limit--;

    const char *qmark = memchr(rest, '?', (size_t)(limit - rest));
    const char *headEnd = qmark ? qmark : limit;
    const char *query = qmark ? (qmark + 1) : NULL;
    size_t queryLen = qmark ? (size_t)(limit - query) : 0;

    while (headEnd > rest && headEnd[-1] == '/') headEnd--;
    if (headEnd == rest) return NO;

    const char *slash = memchr(rest, '/', (size_t)(headEnd - rest));
    const char *cmdEnd = slash ? slash : headEnd;
    const char *subStart = slash ? (slash + 1) : NULL;
    size_t subLen = slash ? (size_t)(headEnd - subStart) : 0;

    char cmd[64];
    if (!percent_decode_strict(rest, (size_t)(cmdEnd - rest), cmd, sizeof(cmd))) return NO;

    if (strcasecmp(cmd, "pause") == 0) {
        if (subLen > 0) return NO;
        if (outAction) *outAction = BTURLActionPause;
        return YES;
    }
    if (strcasecmp(cmd, "resume") == 0) {
        if (subLen > 0) return NO;
        if (outAction) *outAction = BTURLActionResume;
        return YES;
    }
    if (strcasecmp(cmd, "toggle") == 0) {
        if (subLen > 0) return NO;
        if (outAction) *outAction = BTURLActionToggle;
        return YES;
    }
    if (strcasecmp(cmd, "reset") == 0) {
        if (subLen > 0) return NO;
        if (outAction) *outAction = BTURLActionReset;
        return YES;
    }
    if (strcasecmp(cmd, "open") == 0) {
        if (subLen > 0) return NO;
        if (outAction) *outAction = BTURLActionOpen;
        return YES;
    }

    if (strcasecmp(cmd, "start") == 0) {
        char val[64];
        BOOL hasVal = NO;
        if (subLen > 0) {
            hasVal = percent_decode_strict(subStart, subLen, val, sizeof(val));
        } else if (queryLen > 0) {
            hasVal = extract_query_param(query, queryLen, "d", val, sizeof(val)) ||
                     extract_query_param(query, queryLen, "t", val, sizeof(val)) ||
                     extract_query_param(query, queryLen, "time", val, sizeof(val)) ||
                     extract_query_param(query, queryLen, "duration", val, sizeof(val));
        }
        if (!hasVal) return NO;
        const char *vp = val;
        while (*vp && isspace((unsigned char)*vp)) vp++;
        int sec = (*vp == '@') ? parse_target_time_seconds(vp, nowHour, nowMin, nowSec)
                               : parse_time_seconds(vp);
        if (sec <= 0) return NO;
        if (outAction) *outAction = BTURLActionStart;
        if (outValue) *outValue = sec;
        return YES;
    }

    if (strcasecmp(cmd, "adjust") == 0) {
        char val[64];
        BOOL hasVal = NO;
        if (subLen > 0) {
            hasVal = percent_decode_strict(subStart, subLen, val, sizeof(val));
        } else if (queryLen > 0) {
            hasVal = extract_query_param(query, queryLen, "d", val, sizeof(val)) ||
                     extract_query_param(query, queryLen, "delta", val, sizeof(val)) ||
                     extract_query_param(query, queryLen, "by", val, sizeof(val));
        }
        if (!hasVal) return NO;
        const char *vp = val;
        while (*vp && isspace((unsigned char)*vp)) vp++;
        int sign = 1;
        if (*vp == '-') { sign = -1; vp++; }
        else if (*vp == '+') { vp++; }
        int delta = parse_time_seconds(vp);
        if (delta <= 0) return NO;
        if (outAction) *outAction = BTURLActionAdjust;
        if (outValue) *outValue = sign * delta;
        return YES;
    }

    // Bare shorthand: basictimer://25m, basictimer://1:30, basictimer://@14:30, basictimer://+5
    if (subLen > 0 || queryLen > 0) return NO;
    const char *cp = cmd;
    while (*cp && isspace((unsigned char)*cp)) cp++;
    if (*cp == '@') {
        int sec = parse_target_time_seconds(cp, nowHour, nowMin, nowSec);
        if (sec <= 0) return NO;
        if (outAction) *outAction = BTURLActionStart;
        if (outValue) *outValue = sec;
        return YES;
    }
    if (*cp == '+' || *cp == '-') {
        int sign = (*cp == '-') ? -1 : 1;
        int delta = parse_time_seconds(cp + 1);
        if (delta <= 0) return NO;
        if (outAction) *outAction = BTURLActionAdjust;
        if (outValue) *outValue = sign * delta;
        return YES;
    }
    int sec = parse_time_seconds(cp);
    if (sec <= 0) return NO;
    if (outAction) *outAction = BTURLActionStart;
    if (outValue) *outValue = sec;
    return YES;
}

static void build_lock_path(char *out, size_t cap) {
    char tmpDir[256];
    size_t n = confstr(_CS_DARWIN_USER_TEMP_DIR, tmpDir, sizeof(tmpDir));
    if (n > 0 && n < sizeof(tmpDir)) {
        size_t len = strlen(tmpDir);
        while (len > 1 && tmpDir[len - 1] == '/') tmpDir[--len] = '\0';
        snprintf(out, cap, "%s/basictimer.lock", tmpDir);
    } else {
        snprintf(out, cap, "/tmp/basictimer-%u.lock", (unsigned)getuid());
    }
}

// -----------------------------------------------------------------------------
// Direct CALayer glyph-atlas display view (zero drawRect, zero button.title)
// -----------------------------------------------------------------------------

@interface TimerDisplayView : NSView
- (void)setDisplayText:(const char *)text length:(int)len isRed:(BOOL)isRed;
- (void)setProgress:(CGFloat)progress;
- (void)setPausedDimmed:(BOOL)paused;
@end

@implementation TimerDisplayView {
    CGImageRef _normalAtlas;
    CGImageRef _redAtlas;
    CALayer *_badgeLayer;
    CALayer *_progressTrackLayer;
    CALayer *_progressFillLayer;
    CALayer *_slots[kMaxDisplayGlyphs];
    CGFloat _advances[kGlyphCount];
    CGFloat _cellW;
    CGFloat _cellH;
    CGFloat _scale;
    CGFloat _progress;
    int8_t _curGlyphs[kMaxDisplayGlyphs];
    int _curLen;
    BOOL _curRed;
    BOOL _lastDark;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        _cellW = 12.5;
        _cellH = 22.0;
        _scale = 2.0;
        _progress = -1.0;
        _curLen = 0;
        _curRed = NO;
        _lastDark = NO;

        _badgeLayer = [CALayer layer];
        _badgeLayer.cornerRadius = 5.0;
        _badgeLayer.hidden = YES;
        [self.layer addSublayer:_badgeLayer];

        _progressTrackLayer = [CALayer layer];
        _progressTrackLayer.cornerRadius = 0.75;
        _progressTrackLayer.hidden = YES;
        [self.layer addSublayer:_progressTrackLayer];

        _progressFillLayer = [CALayer layer];
        _progressFillLayer.cornerRadius = 0.75;
        _progressFillLayer.hidden = YES;
        [self.layer addSublayer:_progressFillLayer];

        for (int i = 0; i < kMaxDisplayGlyphs; i++) {
            _curGlyphs[i] = -1;
            CALayer *l = [CALayer layer];
            l.hidden = YES;
            l.contentsGravity = kCAGravityResize;
            l.magnificationFilter = kCAFilterLinear;
            l.minificationFilter = kCAFilterLinear;
            [self.layer addSublayer:l];
            _slots[i] = l;
        }
        [self rebuildAtlasesIfNeededForce:YES];
    }
    return self;
}

- (void)dealloc {
    if (_normalAtlas) CGImageRelease(_normalAtlas);
    if (_redAtlas) CGImageRelease(_redAtlas);
}

- (BOOL)isFlipped { return NO; }
- (NSView *)hitTest:(NSPoint)point { return nil; } // Let NSStatusBarButton handle clicks

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self rebuildAtlasesIfNeededForce:NO];
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    CGFloat s = self.window.backingScaleFactor;
    if (s >= 1.0 && fabs(s - _scale) > 0.01) {
        _scale = s;
        [self rebuildAtlasesIfNeededForce:YES];
    }
}

- (void)layout {
    [super layout];
    [self relayoutSlots];
}

- (CGImageRef)createAtlasWithColor:(CGColorRef)cgColor font:(CTFontRef)font {
    size_t pxCellW = (size_t)ceil(_cellW * _scale);
    size_t pxW = pxCellW * kGlyphCount;
    size_t pxH = (size_t)ceil(_cellH * _scale);

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, pxW, pxH, 8, pxW * 4, cs,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return NULL;

    CGContextScaleCTM(ctx, _scale, _scale);
    CGContextSetAllowsAntialiasing(ctx, true);
    CGContextSetShouldAntialias(ctx, true);
    CGContextSetAllowsFontSmoothing(ctx, false);
    CGContextSetAllowsFontSubpixelPositioning(ctx, true);

    CGFloat capH = CTFontGetCapHeight(font);
    CGFloat baselineY = floor((_cellH - capH) * 0.5) + 0.5;

    const void *keys[2] = { kCTFontAttributeName, kCTForegroundColorAttributeName };
    const void *vals[2] = { font, cgColor };
    CFDictionaryRef attrs = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, 2,
                                               &kCFTypeDictionaryKeyCallBacks,
                                               &kCFTypeDictionaryValueCallBacks);

    for (int i = 0; i < kGlyphCount; i++) {
        UniChar uc = (UniChar)kGlyphChars[i];
        CFStringRef str = CFStringCreateWithCharacters(kCFAllocatorDefault, &uc, 1);
        CFAttributedStringRef astr = CFAttributedStringCreate(kCFAllocatorDefault, str, attrs);
        CTLineRef line = CTLineCreateWithAttributedString(astr);

        double adv = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
        _advances[i] = (CGFloat)ceil(adv);
        CGFloat x = (CGFloat)i * _cellW + (_cellW - (CGFloat)adv) * 0.5;

        CGContextSetTextPosition(ctx, x, baselineY);
        CTLineDraw(line, ctx);

        CFRelease(line);
        CFRelease(astr);
        CFRelease(str);
    }

    CFRelease(attrs);
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return img;
}

- (void)rebuildAtlasesIfNeededForce:(BOOL)force {
    NSAppearance *app = self.effectiveAppearance ?: [NSAppearance currentDrawingAppearance];
    NSAppearanceName best = [app bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
    BOOL isDark = [best isEqualToString:NSAppearanceNameDarkAqua];
    if (!force && isDark == _lastDark && _normalAtlas != NULL) {
        return;
    }
    _lastDark = isDark;

    CGFloat s = self.window.backingScaleFactor;
    if (s >= 1.0) _scale = s;

    NSFont *normalFont = [NSFont monospacedDigitSystemFontOfSize:13.0 weight:NSFontWeightMedium];
    NSFont *redFont = [NSFont monospacedDigitSystemFontOfSize:13.0 weight:NSFontWeightSemibold];
    CTFontRef ctNormal = (__bridge CTFontRef)normalFont;
    CTFontRef ctRed = (__bridge CTFontRef)redFont;

    CGColorRef normalCG = CGColorCreateSRGB(isDark ? 1.0 : 0.0,
                                            isDark ? 1.0 : 0.0,
                                            isDark ? 1.0 : 0.0,
                                            isDark ? 0.96 : 0.88);
    CGColorRef badgeRedCG = CGColorCreateSRGB(1.0,
                                              isDark ? 0.271 : 0.231,
                                              isDark ? 0.227 : 0.188,
                                              1.0); // Apple dark/light systemRed
    CGColorRef badgeTextCG = CGColorCreateSRGB(1.0, 1.0, 1.0, 1.0);

    CGImageRef newRed = [self createAtlasWithColor:badgeTextCG font:ctRed];
    CGImageRef newNormal = [self createAtlasWithColor:normalCG font:ctNormal];

    CGColorRelease(normalCG);
    CGColorRelease(badgeTextCG);

    if (_normalAtlas) CGImageRelease(_normalAtlas);
    if (_redAtlas) CGImageRelease(_redAtlas);
    _normalAtlas = newNormal;
    _redAtlas = newRed;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _badgeLayer.backgroundColor = badgeRedCG;
    CGColorRelease(badgeRedCG);
    CGColorRef trackCG = CGColorCreateSRGB(isDark ? 1.0 : 0.0,
                                           isDark ? 1.0 : 0.0,
                                           isDark ? 1.0 : 0.0,
                                           isDark ? 0.16 : 0.11);
    CGColorRef fillCG  = CGColorCreateSRGB(isDark ? 1.0 : 0.0,
                                           isDark ? 1.0 : 0.0,
                                           isDark ? 1.0 : 0.0,
                                           isDark ? 0.74 : 0.64);
    _progressTrackLayer.backgroundColor = trackCG;
    _progressFillLayer.backgroundColor = fillCG;
    CGColorRelease(trackCG);
    CGColorRelease(fillCG);
    id activeContents = (__bridge id)(_curRed ? _redAtlas : _normalAtlas);
    for (int i = 0; i < kMaxDisplayGlyphs; i++) {
        _slots[i].contents = activeContents;
        _slots[i].contentsScale = _scale;
    }
    [self relayoutSlots];
    [CATransaction commit];
}

- (void)layoutProgressLayers {
    CGFloat bw = self.bounds.size.width;
    CGFloat bh = self.bounds.size.height;
    CGFloat barH = 1.5;
    CGFloat barY = floor((bh - _cellH) * 0.5) + 1.5;
    if (barY < 1.0) barY = 1.0;
    CGFloat trackX = 4.0;
    CGFloat trackW = MAX(0.0, bw - 8.0);
    _progressTrackLayer.frame = CGRectMake(trackX, barY, trackW, barH);
    CGFloat p = (_progress > 0.0) ? MIN(1.0, _progress) : 0.0;
    CGFloat fillW = (p > 0.0 && trackW > 0.0) ? MAX(1.5, round(trackW * p * _scale) / _scale) : 0.0;
    if (fillW > trackW) fillW = trackW;
    _progressFillLayer.frame = CGRectMake(trackX, barY, fillW, barH);
}

- (void)setProgress:(CGFloat)progress {
    CGFloat next = (progress < 0.0) ? -1.0 : MIN(1.0, progress);
    BOOL nextHidden = (next < 0.0);
    if (nextHidden == _progressTrackLayer.hidden &&
        (nextHidden || fabs(next - _progress) < 0.002)) {
        return;
    }
    _progress = next;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _progressTrackLayer.hidden = nextHidden;
    _progressFillLayer.hidden = nextHidden;
    if (!nextHidden) {
        [self layoutProgressLayers];
    }
    [CATransaction commit];
}

- (void)relayoutSlots {
    CGFloat bw = self.bounds.size.width;
    CGFloat bh = self.bounds.size.height;
    CGFloat pillH = 18.0;
    _badgeLayer.frame = CGRectMake(2.0, floor((bh - pillH) * 0.5), MAX(0.0, bw - 4.0), pillH);
    [self layoutProgressLayers];

    if (_curLen <= 0) return;
    CGFloat totalW = 0.0;
    for (int i = 0; i < _curLen; i++) {
        int idx = _curGlyphs[i];
        totalW += (idx >= 0 && idx < kGlyphCount) ? _advances[idx] : 8.0;
    }
    CGFloat x = floor((bw - totalW) * 0.5);
    CGFloat y = floor((bh - _cellH) * 0.5);

    for (int i = 0; i < _curLen; i++) {
        int idx = _curGlyphs[i];
        CGFloat adv = (idx >= 0 && idx < kGlyphCount) ? _advances[idx] : 8.0;
        CGFloat slotX = x - (_cellW - adv) * 0.5;
        _slots[i].frame = CGRectMake(slotX, y, _cellW, _cellH);
        x += adv;
    }
}

- (void)setDisplayText:(const char *)text length:(int)len isRed:(BOOL)isRed {
    if (len > kMaxDisplayGlyphs) len = kMaxDisplayGlyphs;
    int8_t nextGlyphs[kMaxDisplayGlyphs];
    for (int i = 0; i < len; i++) {
        nextGlyphs[i] = (int8_t)glyph_index_for_char(text[i]);
    }

    BOOL lenChanged = (len != _curLen);
    BOOL colorChanged = (isRed != _curRed);
    BOOL anyGlyphChanged = lenChanged || colorChanged;
    if (!anyGlyphChanged) {
        for (int i = 0; i < len; i++) {
            if (nextGlyphs[i] != _curGlyphs[i]) {
                anyGlyphChanged = YES;
                break;
            }
        }
    }
    if (!anyGlyphChanged) return;

    CGFloat invCount = 1.0 / (CGFloat)kGlyphCount;
    id activeContents = (__bridge id)(isRed ? _redAtlas : _normalAtlas);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    if (colorChanged) {
        _badgeLayer.hidden = !isRed;
        for (int i = 0; i < kMaxDisplayGlyphs; i++) {
            _slots[i].contents = activeContents;
        }
        _curRed = isRed;
        if (isRed) {
            if (![NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion) {
                CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
                pulse.fromValue = @1.0;
                pulse.toValue = @0.30;
                pulse.duration = 0.45;
                pulse.autoreverses = YES;
                pulse.repeatCount = 5;
                pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
                pulse.removedOnCompletion = YES;
                [self.layer addAnimation:pulse forKey:@"finishedPulse"];
            }
        } else {
            [self.layer removeAnimationForKey:@"finishedPulse"];
        }
    }

    BOOL needsRelayout = lenChanged;
    for (int i = 0; i < len; i++) {
        if (lenChanged || nextGlyphs[i] != _curGlyphs[i]) {
            int oldIdx = _curGlyphs[i];
            int newIdx = nextGlyphs[i];
            if (oldIdx < 0 || newIdx < 0 || _advances[oldIdx] != _advances[newIdx]) {
                needsRelayout = YES;
            }
            _curGlyphs[i] = (int8_t)newIdx;
            if (newIdx >= 0) {
                _slots[i].contentsRect = CGRectMake((CGFloat)newIdx * invCount, 0.0, invCount, 1.0);
                _slots[i].hidden = NO;
            } else {
                _slots[i].hidden = YES;
            }
        }
    }
    for (int i = len; i < _curLen; i++) {
        _slots[i].hidden = YES;
        _curGlyphs[i] = -1;
    }
    _curLen = len;

    if (needsRelayout) {
        [self relayoutSlots];
    }

    [CATransaction commit];
}

- (void)setPausedDimmed:(BOOL)paused {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.layer.opacity = paused ? 0.48f : 1.0f;
    [CATransaction commit];
}

@end

// -----------------------------------------------------------------------------
// Ephemeral zero-NSTextField, zero-NSMenu floating input bar
// -----------------------------------------------------------------------------

@class InputView;

@protocol InputViewDelegate <NSObject>
- (void)inputViewDidSubmitText:(const char *)text;
- (void)inputViewDidSubmitSeconds:(int)seconds;
- (void)inputViewDidSavePresetAtIndex:(int)index seconds:(int)seconds;
- (void)inputViewDidResetPresets;
- (void)inputViewDidTogglePause;
- (void)inputViewDidRequestReset;
- (void)inputViewDidRequestQuit;
- (void)inputViewDidToggleLaunchAtLogin;
- (void)inputViewDidRequestUpdateAction;
- (void)inputViewDidCancel;
@end

@interface KeyPanel : NSPanel
@end

@implementation KeyPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@interface InputView : NSView
@property (nonatomic, weak) id<InputViewDelegate> delegate;
- (void)configurePlaceholder:(const char *)placeholder
                       state:(TimerVisualState)state
            remainingSeconds:(int)remainingSeconds
                lastDuration:(int)lastDuration
               presetSeconds:(const int *)presetSeconds
          launchAtLoginState:(LaunchAtLoginState)launchAtLoginState
              currentVersion:(const char *)currentVersion
                 updateState:(UpdateCheckState)updateState
               latestVersion:(const char *)latestVersion;
- (void)updatePlaceholder:(const char *)placeholder remainingSeconds:(int)remainingSeconds;
- (void)updateTimerState:(TimerVisualState)state
             placeholder:(const char *)placeholder
        remainingSeconds:(int)remainingSeconds
            lastDuration:(int)lastDuration;
- (void)updatePresets:(const int *)presetSeconds flashIndex:(int)flashIndex;
- (void)updateLaunchAtLoginState:(LaunchAtLoginState)launchAtLoginState;
- (void)updateFooterState:(UpdateCheckState)updateState latestVersion:(const char *)latestVersion;
- (void)flashError;
@end

@implementation InputView {
    char _buf[16];
    char _placeholder[32];
    char _currentVersion[16];
    char _latestVersion[16];
    int _presetSeconds[4];
    char _presetLabels[4][8];
    int _len;
    int _hoveredHit; // 0 = none, 1 = pause/play, 2 = reset, 3 = quit, 4 = update footer, 5 = launch at login, 10..13 = preset 0..3
    int _editingPresetIndex; // -1 = normal timer input, 0..3 = editing that preset pill
    int _savedPresetFlash; // -1 = none, 0..3 = saved pill, -2 = all pills reset
    int _remainingSeconds;
    int _lastDuration;
    TimerVisualState _timerState;
    LaunchAtLoginState _launchAtLoginState;
    UpdateCheckState _updateState;
    BOOL _errorFlash;
    NSTrackingArea *_trackingArea;
}

static const NSRect kFieldRect  = {{7.0, 86.0}, {134.0, 26.0}};
static const NSRect kPauseRect  = {{147.0, 86.0}, {24.0, 26.0}};
static const NSRect kResetRect  = {{174.0, 86.0}, {24.0, 26.0}};
static const NSRect kQuitRect   = {{201.0, 86.0}, {24.0, 26.0}};
static const NSRect kLoginRect  = {{7.0, 26.0}, {218.0, 23.0}};
static const NSRect kUpdateRect = {{112.0, 4.0}, {114.0, 18.0}};

static NSRect preset_rect_at(int i) {
    return NSMakeRect(7.0 + (CGFloat)i * 56.0, 55.0, 50.0, 23.0);
}

- (void)applyPresets:(const int *)presetSeconds {
    for (int i = 0; i < kPresetCount; i++) {
        int s = (presetSeconds && presetSeconds[i] > 0) ? presetSeconds[i] : kDefaultPresetSeconds[i];
        _presetSeconds[i] = s;
        format_preset_label(s, _presetLabels[i]);
    }
}

- (void)configurePlaceholder:(const char *)placeholder
                       state:(TimerVisualState)state
            remainingSeconds:(int)remainingSeconds
                lastDuration:(int)lastDuration
               presetSeconds:(const int *)presetSeconds
          launchAtLoginState:(LaunchAtLoginState)launchAtLoginState
              currentVersion:(const char *)currentVersion
                 updateState:(UpdateCheckState)updateState
               latestVersion:(const char *)latestVersion {
    if (placeholder && placeholder[0] != '\0') {
        strlcpy(_placeholder, placeholder, sizeof(_placeholder));
    } else {
        strlcpy(_placeholder, kDefaultPlaceholder, sizeof(_placeholder));
    }
    strlcpy(_currentVersion, (currentVersion && currentVersion[0]) ? currentVersion : "v1.5.0", sizeof(_currentVersion));
    strlcpy(_latestVersion, latestVersion ? latestVersion : "", sizeof(_latestVersion));
    [self applyPresets:presetSeconds];
    _editingPresetIndex = -1;
    _savedPresetFlash = -1;
    _timerState = state;
    _launchAtLoginState = launchAtLoginState;
    _updateState = updateState;
    _remainingSeconds = remainingSeconds > 0 ? remainingSeconds : 0;
    _lastDuration = lastDuration > 0 ? lastDuration : 0;
}

- (void)updatePlaceholder:(const char *)placeholder remainingSeconds:(int)remainingSeconds {
    BOOL remChanged = (remainingSeconds != _remainingSeconds);
    BOOL phChanged = (placeholder && strcmp(_placeholder, placeholder) != 0);
    if (!remChanged && !phChanged) return;
    _remainingSeconds = remainingSeconds > 0 ? remainingSeconds : 0;
    if (placeholder) {
        strlcpy(_placeholder, placeholder, sizeof(_placeholder));
    }
    if (_len == 0 || (_len > 0 && (_buf[0] == '+' || _buf[0] == '-' || _buf[0] == '@'))) {
        [self setNeedsDisplay:YES];
    }
}

- (void)updateTimerState:(TimerVisualState)state
             placeholder:(const char *)placeholder
        remainingSeconds:(int)remainingSeconds
            lastDuration:(int)lastDuration {
    _timerState = state;
    _remainingSeconds = remainingSeconds > 0 ? remainingSeconds : 0;
    _lastDuration = lastDuration > 0 ? lastDuration : 0;
    if (placeholder && placeholder[0] != '\0') {
        strlcpy(_placeholder, placeholder, sizeof(_placeholder));
    } else {
        strlcpy(_placeholder, kDefaultPlaceholder, sizeof(_placeholder));
    }
    [self setNeedsDisplay:YES];
}

- (void)updatePresets:(const int *)presetSeconds flashIndex:(int)flashIndex {
    [self applyPresets:presetSeconds];
    _savedPresetFlash = flashIndex;
    [self setNeedsDisplay:YES];
    if (flashIndex != -1) {
        __weak InputView *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(450 * NSEC_PER_MSEC)),
                       dispatch_get_main_queue(), ^{
            InputView *strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf->_savedPresetFlash = -1;
            [strongSelf setNeedsDisplay:YES];
        });
    }
}

- (void)updateLaunchAtLoginState:(LaunchAtLoginState)launchAtLoginState {
    if (_launchAtLoginState == launchAtLoginState) return;
    _launchAtLoginState = launchAtLoginState;
    [self setNeedsDisplay:YES];
}

- (void)updateFooterState:(UpdateCheckState)updateState latestVersion:(const char *)latestVersion {
    _updateState = updateState;
    strlcpy(_latestVersion, latestVersion ? latestVersion : "", sizeof(_latestVersion));
    [self setNeedsDisplay:YES];
}

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)isOpaque { return NO; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_trackingArea) {
        [self removeTrackingArea:_trackingArea];
    }
    _trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                 options:(NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways)
                                                   owner:self
                                                userInfo:nil];
    [self addTrackingArea:_trackingArea];
}

- (void)flashError {
    _errorFlash = YES;
    [self setNeedsDisplay:YES];
    __weak InputView *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(350 * NSEC_PER_MSEC)),
                   dispatch_get_main_queue(), ^{
        InputView *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_errorFlash = NO;
        [strongSelf setNeedsDisplay:YES];
    });
}

- (void)drawText:(const char *)utf8 atPoint:(NSPoint)pt font:(CTFontRef)font color:(CGColorRef)color outWidth:(CGFloat *)outW {
    CFStringRef str = CFStringCreateWithCString(kCFAllocatorDefault, utf8, kCFStringEncodingUTF8);
    if (!str) return;
    const void *keys[2] = { kCTFontAttributeName, kCTForegroundColorAttributeName };
    const void *vals[2] = { font, color };
    CFDictionaryRef attrs = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, 2,
                                               &kCFTypeDictionaryKeyCallBacks,
                                               &kCFTypeDictionaryValueCallBacks);
    CFAttributedStringRef astr = CFAttributedStringCreate(kCFAllocatorDefault, str, attrs);
    CTLineRef line = CTLineCreateWithAttributedString(astr);
    if (outW) *outW = (CGFloat)CTLineGetTypographicBounds(line, NULL, NULL, NULL);

    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    CGContextSetTextPosition(ctx, pt.x, pt.y);
    CTLineDraw(line, ctx);

    CFRelease(line);
    CFRelease(astr);
    CFRelease(attrs);
    CFRelease(str);
}

- (void)drawPauseIconInContext:(CGContextRef)ctx center:(CGPoint)c color:(CGColorRef)color {
    CGContextSaveGState(ctx);
    CGContextSetFillColorWithColor(ctx, color);
    CGPathRef leftBar  = CGPathCreateWithRoundedRect(CGRectMake(c.x - 3.6, c.y - 4.6, 2.4, 9.2), 0.9, 0.9, NULL);
    CGPathRef rightBar = CGPathCreateWithRoundedRect(CGRectMake(c.x + 1.2, c.y - 4.6, 2.4, 9.2), 0.9, 0.9, NULL);
    CGContextAddPath(ctx, leftBar);
    CGContextAddPath(ctx, rightBar);
    CGContextFillPath(ctx);
    CGPathRelease(leftBar);
    CGPathRelease(rightBar);
    CGContextRestoreGState(ctx);
}

- (void)drawPlayIconInContext:(CGContextRef)ctx center:(CGPoint)c color:(CGColorRef)color {
    CGContextSaveGState(ctx);
    CGContextSetFillColorWithColor(ctx, color);
    CGContextSetStrokeColorWithColor(ctx, color);
    CGContextSetLineWidth(ctx, 1.2);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextMoveToPoint(ctx, c.x - 2.6, c.y - 4.2);
    CGContextAddLineToPoint(ctx, c.x - 2.6, c.y + 4.2);
    CGContextAddLineToPoint(ctx, c.x + 4.0, c.y);
    CGContextClosePath(ctx);
    CGContextDrawPath(ctx, kCGPathFillStroke);
    CGContextRestoreGState(ctx);
}

- (void)drawResetIconInContext:(CGContextRef)ctx center:(CGPoint)c color:(CGColorRef)color {
    CGContextSaveGState(ctx);
    CGContextSetStrokeColorWithColor(ctx, color);
    CGContextSetLineWidth(ctx, 1.55);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);

    // 285-degree circular arc ending at top-left
    CGFloat r = 4.8;
    CGFloat startAngle = (CGFloat)(135.0 * M_PI / 180.0);
    CGFloat endAngle   = (CGFloat)(-150.0 * M_PI / 180.0);
    CGContextAddArc(ctx, c.x, c.y, r, startAngle, endAngle, 1);
    CGContextStrokePath(ctx);

    // Crisp counter-clockwise arrowhead at top-left of arc
    CGFloat ax = c.x + r * cos(startAngle);
    CGFloat ay = c.y + r * sin(startAngle);
    CGContextMoveToPoint(ctx, ax - 0.5, ay + 3.0);
    CGContextAddLineToPoint(ctx, ax, ay);
    CGContextAddLineToPoint(ctx, ax + 3.0, ay + 0.4);
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);
}

- (void)drawQuitIconInContext:(CGContextRef)ctx center:(CGPoint)c color:(CGColorRef)color {
    CGContextSaveGState(ctx);
    CGContextSetStrokeColorWithColor(ctx, color);
    CGContextSetLineWidth(ctx, 1.55);
    CGContextSetLineCap(ctx, kCGLineCapRound);

    CGFloat d = 3.9;
    CGContextMoveToPoint(ctx, c.x - d, c.y - d);
    CGContextAddLineToPoint(ctx, c.x + d, c.y + d);
    CGContextMoveToPoint(ctx, c.x - d, c.y + d);
    CGContextAddLineToPoint(ctx, c.x + d, c.y - d);
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);
}

- (void)drawRect:(NSRect)dirtyRect {
    NSRect bounds = self.bounds;
    NSAppearance *app = self.effectiveAppearance ?: [NSAppearance currentDrawingAppearance];
    BOOL isDark = [[app bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]]
                   isEqualToString:NSAppearanceNameDarkAqua];

    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;

    // 1. Outer popover pill
    CGPathRef outer = CGPathCreateWithRoundedRect(NSInsetRect(bounds, 0.5, 0.5), 11.0, 11.0, NULL);
    CGContextSetRGBFillColor(ctx, isDark ? 0.145 : 0.975, isDark ? 0.145 : 0.975, isDark ? 0.157 : 0.985, 0.97);
    CGContextAddPath(ctx, outer);
    CGContextFillPath(ctx);

    CGContextSetRGBStrokeColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.16 : 0.12);
    CGContextSetLineWidth(ctx, 1.0);
    CGContextAddPath(ctx, outer);
    CGContextStrokePath(ctx);
    CGPathRelease(outer);

    // Subtle inner hairline rim on dark mode for crisp glass edge
    if (isDark) {
        CGPathRef innerRim = CGPathCreateWithRoundedRect(NSInsetRect(bounds, 1.5, 1.5), 10.0, 10.0, NULL);
        CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.05);
        CGContextSetLineWidth(ctx, 1.0);
        CGContextAddPath(ctx, innerRim);
        CGContextStrokePath(ctx);
        CGPathRelease(innerRim);
    }

    // 2. Recessed input well with focus / error ring
    CGPathRef well = CGPathCreateWithRoundedRect(NSInsetRect(kFieldRect, 0.5, 0.5), 7.0, 7.0, NULL);
    CGContextSetRGBFillColor(ctx, isDark ? 0.09 : 1.0, isDark ? 0.09 : 1.0, isDark ? 0.10 : 1.0, 0.98);
    CGContextAddPath(ctx, well);
    CGContextFillPath(ctx);

    if (_errorFlash) {
        CGContextSetRGBStrokeColor(ctx, 1.0, 0.27, 0.23, 0.95);
        CGContextSetLineWidth(ctx, 1.5);
    } else {
        CGContextSetRGBStrokeColor(ctx, 0.04, 0.52, 1.0, isDark ? 0.65 : 0.55);
        CGContextSetLineWidth(ctx, 1.25);
    }
    CGContextAddPath(ctx, well);
    CGContextStrokePath(ctx);
    CGPathRelease(well);

    // 3. Input text / peek placeholder & static rounded caret
    NSFont *textFont = [NSFont monospacedDigitSystemFontOfSize:13.0 weight:NSFontWeightMedium];
    NSFont *phFont   = [NSFont monospacedDigitSystemFontOfSize:12.0 weight:NSFontWeightRegular];
    CTFontRef ctText = (__bridge CTFontRef)textFont;
    CTFontRef ctPh   = (__bridge CTFontRef)phFont;

    CGColorRef fg     = CGColorCreateSRGB(isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.96 : 0.90);
    CGColorRef muted  = CGColorCreateSRGB(isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.42 : 0.44);
    CGColorRef accent = CGColorCreateSRGB(0.04, 0.52, 1.0, 0.95);

    CGFloat textX = kFieldRect.origin.x + 9.0;
    CGFloat textY = kFieldRect.origin.y + 8.5;
    CGFloat caretX = textX - 1.0;

    if (_len == 0) {
        char editPh[32];
        const char *ph;
        if (_editingPresetIndex >= 0 && _editingPresetIndex < kPresetCount) {
            snprintf(editPh, sizeof(editPh), "Edit %s...", _presetLabels[_editingPresetIndex]);
            ph = editPh;
        } else {
            ph = (_placeholder[0] != '\0') ? _placeholder : kDefaultPlaceholder;
        }
        [self drawText:ph atPoint:NSMakePoint(textX + 2.0, textY) font:ctPh color:muted outWidth:NULL];
    } else {
        CGFloat textW = 0.0;
        [self drawText:_buf atPoint:NSMakePoint(textX, textY) font:ctText color:fg outWidth:&textW];
        caretX = textX + ceil(textW) + 1.5;
        CGFloat maxCaretX = NSMaxX(kFieldRect) - 7.0;
        if (caretX > maxCaretX) caretX = maxCaretX;
    }

    CGPathRef caret = CGPathCreateWithRoundedRect(CGRectMake(caretX, kFieldRect.origin.y + 5.5, 1.6, 15.0), 0.8, 0.8, NULL);
    if (_errorFlash) {
        CGContextSetRGBFillColor(ctx, 1.0, 0.27, 0.23, 0.95);
    } else {
        CGContextSetFillColorWithColor(ctx, accent);
    }
    CGContextAddPath(ctx, caret);
    CGContextFillPath(ctx);
    CGPathRelease(caret);

    // 4. Hover pills + vector Pause/Play, Reset & Quit icons
    BOOL pauseEnabled = (_timerState == TimerVisualStateRunning || _timerState == TimerVisualStatePaused || _lastDuration > 0);
    if (_hoveredHit == 1 && pauseEnabled) {
        CGPathRef p = CGPathCreateWithRoundedRect(kPauseRect, 7.0, 7.0, NULL);
        CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.12 : 0.07);
        CGContextAddPath(ctx, p);
        CGContextFillPath(ctx);
        CGPathRelease(p);
    } else if (_hoveredHit == 2) {
        CGPathRef p = CGPathCreateWithRoundedRect(kResetRect, 7.0, 7.0, NULL);
        CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.12 : 0.07);
        CGContextAddPath(ctx, p);
        CGContextFillPath(ctx);
        CGPathRelease(p);
    } else if (_hoveredHit == 3) {
        CGPathRef p = CGPathCreateWithRoundedRect(kQuitRect, 7.0, 7.0, NULL);
        CGContextSetRGBFillColor(ctx, 1.0, 0.27, 0.23, isDark ? 0.22 : 0.14);
        CGContextAddPath(ctx, p);
        CGContextFillPath(ctx);
        CGPathRelease(p);
    }

    CGColorRef iconDim    = CGColorCreateSRGB(isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.24 : 0.22);
    CGColorRef iconNormal = CGColorCreateSRGB(isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.62 : 0.55);
    CGColorRef iconHover  = CGColorCreateSRGB(isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.95 : 0.88);
    CGColorRef iconRed    = CGColorCreateSRGB(1.0, isDark ? 0.271 : 0.231, isDark ? 0.227 : 0.188, 1.0);

    CGPoint pauseCenter = CGPointMake(NSMidX(kPauseRect), NSMidY(kPauseRect));
    CGColorRef pauseColor = !pauseEnabled ? iconDim : ((_hoveredHit == 1) ? iconHover : iconNormal);
    if (_timerState == TimerVisualStateRunning) {
        [self drawPauseIconInContext:ctx center:pauseCenter color:pauseColor];
    } else {
        [self drawPlayIconInContext:ctx center:pauseCenter color:pauseColor];
    }

    [self drawResetIconInContext:ctx
                          center:CGPointMake(NSMidX(kResetRect), NSMidY(kResetRect))
                           color:(_hoveredHit == 2) ? iconHover : iconNormal];
    [self drawQuitIconInContext:ctx
                         center:CGPointMake(NSMidX(kQuitRect), NSMidY(kQuitRect))
                          color:(_hoveredHit == 3) ? iconRed : iconNormal];

    // 5. Bottom 1-click preset pills (5m, 15m, 25m, 50m)
    NSFont *presetFont = [NSFont monospacedDigitSystemFontOfSize:11.5 weight:NSFontWeightMedium];
    CTFontRef ctPreset = (__bridge CTFontRef)presetFont;
    CGFloat presetCapH = CTFontGetCapHeight(ctPreset);
    CGColorRef presetFg = CGColorCreateSRGB(isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.80 : 0.72);

    for (int i = 0; i < kPresetCount; i++) {
        NSRect pr = preset_rect_at(i);
        BOOL hovered = (_hoveredHit == 10 + i);
        BOOL editing = (_editingPresetIndex == i);
        BOOL flashed = (_savedPresetFlash == i || _savedPresetFlash == -2);
        BOOL accented = (editing || flashed);
        CGPathRef pill = CGPathCreateWithRoundedRect(NSInsetRect(pr, 0.5, 0.5), 6.5, 6.5, NULL);

        if (accented) {
            CGContextSetRGBFillColor(ctx, 0.04, 0.52, 1.0, isDark ? 0.24 : 0.14);
        } else {
            CGContextSetRGBFillColor(ctx,
                                     isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0,
                                     hovered ? (isDark ? 0.15 : 0.10) : (isDark ? 0.06 : 0.04));
        }
        CGContextAddPath(ctx, pill);
        CGContextFillPath(ctx);

        if (accented) {
            CGContextSetRGBStrokeColor(ctx, 0.04, 0.52, 1.0, 0.85);
            CGContextSetLineWidth(ctx, 1.25);
        } else {
            CGContextSetRGBStrokeColor(ctx,
                                       isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0,
                                       hovered ? (isDark ? 0.22 : 0.16) : (isDark ? 0.09 : 0.08));
            CGContextSetLineWidth(ctx, 1.0);
        }
        CGContextAddPath(ctx, pill);
        CGContextStrokePath(ctx);
        CGPathRelease(pill);

        CFStringRef str = CFStringCreateWithCString(kCFAllocatorDefault, _presetLabels[i], kCFStringEncodingASCII);
        const void *keys[2] = { kCTFontAttributeName, kCTForegroundColorAttributeName };
        const void *vals[2] = { ctPreset, accented ? accent : (hovered ? iconHover : presetFg) };
        CFDictionaryRef attrs = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, 2,
                                                   &kCFTypeDictionaryKeyCallBacks,
                                                   &kCFTypeDictionaryValueCallBacks);
        CFAttributedStringRef astr = CFAttributedStringCreate(kCFAllocatorDefault, str, attrs);
        CTLineRef line = CTLineCreateWithAttributedString(astr);
        double tw = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
        CGFloat lx = pr.origin.x + floor((pr.size.width - (CGFloat)tw) * 0.5);
        CGFloat ly = pr.origin.y + floor((pr.size.height - presetCapH) * 0.5) + 0.5;
        CGContextSetTextPosition(ctx, lx, ly);
        CTLineDraw(line, ctx);
        CFRelease(line);
        CFRelease(astr);
        CFRelease(attrs);
        CFRelease(str);
    }

    // 5b. Dedicated Launch at Login toggle row (matching QuietBar & ClipBar)
    {
        BOOL loginAvail = (_launchAtLoginState != LaunchAtLoginStateUnavailable);
        BOOL loginOn = (_launchAtLoginState == LaunchAtLoginStateEnabled);
        BOOL needsApprove = (_launchAtLoginState == LaunchAtLoginStateRequiresApproval);
        BOOL loginHov = (_hoveredHit == 5 && loginAvail);

        CGPathRef loginPill = CGPathCreateWithRoundedRect(NSInsetRect(kLoginRect, 0.5, 0.5), 6.5, 6.5, NULL);
        CGContextSetRGBFillColor(ctx,
                                 isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0,
                                 loginHov ? (isDark ? 0.15 : 0.10) : (isDark ? 0.06 : 0.04));
        CGContextAddPath(ctx, loginPill);
        CGContextFillPath(ctx);

        CGContextSetRGBStrokeColor(ctx,
                                   isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0,
                                   loginHov ? (isDark ? 0.22 : 0.16) : (isDark ? 0.09 : 0.08));
        CGContextSetLineWidth(ctx, 1.0);
        CGContextAddPath(ctx, loginPill);
        CGContextStrokePath(ctx);
        CGPathRelease(loginPill);

        NSFont *loginFont = [NSFont systemFontOfSize:11.5 weight:(loginOn ? NSFontWeightMedium : NSFontWeightRegular)];
        CTFontRef ctLogin = (__bridge CTFontRef)loginFont;
        CGFloat loginCapH = CTFontGetCapHeight(ctLogin);
        CGFloat loginTextY = kLoginRect.origin.y + floor((kLoginRect.size.height - loginCapH) * 0.5) + 0.5;
        CGColorRef loginLabelCol = !loginAvail ? muted : ((loginOn || loginHov) ? iconHover : presetFg);
        [self drawText:"Launch at Login"
               atPoint:NSMakePoint(kLoginRect.origin.x + 9.0, loginTextY)
                  font:ctLogin
                 color:loginLabelCol
              outWidth:NULL];

        if (needsApprove) {
            NSFont *appFont = [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium];
            CTFontRef ctApp = (__bridge CTFontRef)appFont;
            CGColorRef amberCG = CGColorCreateSRGB(1.0, isDark ? 0.624 : 0.584, isDark ? 0.039 : 0.0, 1.0);
            const char *appLbl = "Approve \xE2\x86\x97";
            CFStringRef as = CFStringCreateWithCString(kCFAllocatorDefault, appLbl, kCFStringEncodingUTF8);
            const void *akeys[2] = { kCTFontAttributeName, kCTForegroundColorAttributeName };
            const void *avals[2] = { ctApp, amberCG };
            CFDictionaryRef aattrs = CFDictionaryCreate(kCFAllocatorDefault, akeys, avals, 2,
                                                        &kCFTypeDictionaryKeyCallBacks,
                                                        &kCFTypeDictionaryValueCallBacks);
            CFAttributedStringRef aastr = CFAttributedStringCreate(kCFAllocatorDefault, as, aattrs);
            CTLineRef aline = CTLineCreateWithAttributedString(aastr);
            double aw = CTLineGetTypographicBounds(aline, NULL, NULL, NULL);
            CGContextSetTextPosition(ctx, NSMaxX(kLoginRect) - 9.0 - ceil(aw), loginTextY);
            CTLineDraw(aline, ctx);
            CFRelease(aline);
            CFRelease(aastr);
            CFRelease(aattrs);
            CFRelease(as);
            CGColorRelease(amberCG);
        } else {
            CGFloat swW = 26.0, swH = 14.0;
            NSRect swRect = NSMakeRect(NSMaxX(kLoginRect) - 9.0 - swW,
                                       kLoginRect.origin.y + (kLoginRect.size.height - swH) * 0.5,
                                       swW, swH);
            CGPathRef swPath = CGPathCreateWithRoundedRect(swRect, 7.0, 7.0, NULL);
            if (loginOn) {
                CGContextSetRGBFillColor(ctx, 0.19, isDark ? 0.82 : 0.65, 0.35, 1.0);
            } else {
                CGContextSetRGBFillColor(ctx,
                                         isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0,
                                         loginAvail ? (isDark ? 0.22 : 0.18) : (isDark ? 0.10 : 0.08));
            }
            CGContextAddPath(ctx, swPath);
            CGContextFillPath(ctx);
            CGPathRelease(swPath);

            CGFloat knobCX = loginOn ? (NSMaxX(swRect) - 7.0) : (NSMinX(swRect) + 7.0);
            CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, loginAvail ? 0.96 : 0.45);
            CGContextAddArc(ctx, knobCX, NSMidY(swRect), 5.0, 0.0, 2.0 * M_PI, 0);
            CGContextFillPath(ctx);
        }
    }

    // 6. Subtle version & update-check footer (or contextual hover/edit hint)
    NSFont *footFont = [NSFont systemFontOfSize:10.5 weight:NSFontWeightRegular];
    NSFont *footBold = [NSFont systemFontOfSize:10.5 weight:NSFontWeightMedium];
    CTFontRef ctFoot = (__bridge CTFontRef)footFont;
    CTFontRef ctFootBold = (__bridge CTFontRef)footBold;
    CGColorRef footMuted = CGColorCreateSRGB(isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.34 : 0.38);
    CGColorRef footHint  = CGColorCreateSRGB(isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.56 : 0.56);
    CGColorRef footHover = CGColorCreateSRGB(isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.72 : 0.72);
    CGColorRef footGreen = CGColorCreateSRGB(0.19, isDark ? 0.82 : 0.65, 0.35, isDark ? 0.85 : 0.90);

    CGFloat footY = 9.0;
    char hintBuf[64] = "";
    BOOL hintAccent = NO;
    if (_hoveredHit == 1 && pauseEnabled) {
        if (_timerState == TimerVisualStateRunning) {
            strlcpy(hintBuf, "Pause timer", sizeof(hintBuf));
        } else if (_timerState == TimerVisualStatePaused) {
            strlcpy(hintBuf, "Resume timer", sizeof(hintBuf));
        } else if (_lastDuration > 0) {
            char durLbl[8];
            format_preset_label(_lastDuration, durLbl);
            snprintf(hintBuf, sizeof(hintBuf), "Replay %s", durLbl);
        }
    } else if (_hoveredHit == 2) {
        strlcpy(hintBuf, "Reset \xC2\xB7 \xE2\x8C\xA5-click resets pills", sizeof(hintBuf));
    } else if (_hoveredHit == 3) {
        strlcpy(hintBuf, "Quit BasicTimer", sizeof(hintBuf));
    } else if (_hoveredHit == 5) {
        strlcpy(hintBuf, launch_login_hover_hint(_launchAtLoginState), sizeof(hintBuf));
    } else if (_hoveredHit >= 10 && _hoveredHit < 10 + kPresetCount) {
        int pidx = _hoveredHit - 10;
        if (_len == 0) {
            snprintf(hintBuf, sizeof(hintBuf), "Start %s \xC2\xB7 Right/\xE2\x8C\xA5-click to edit", _presetLabels[pidx]);
        } else {
            strlcpy(hintBuf, "Click to start \xC2\xB7 Right/\xE2\x8C\xA5-click saves", sizeof(hintBuf));
        }
    } else if (_len > 0) {
        int nowH = 0, nowM = 0, nowS = 0;
        if (_buf[0] == '@') {
            time_t nowT = time(NULL);
            struct tm lt;
            if (localtime_r(&nowT, &lt)) {
                nowH = lt.tm_hour;
                nowM = lt.tm_min;
                nowS = lt.tm_sec;
            }
        }
        if (format_input_preview(_buf, _timerState, _remainingSeconds,
                                 (_editingPresetIndex >= 0), nowH, nowM, nowS, hintBuf)) {
            hintAccent = (_editingPresetIndex >= 0);
        } else if (_editingPresetIndex >= 0 && _editingPresetIndex < kPresetCount) {
            strlcpy(hintBuf, "Enter to save \xC2\xB7 Esc to cancel", sizeof(hintBuf));
            hintAccent = YES;
        }
    } else if (_editingPresetIndex >= 0 && _editingPresetIndex < kPresetCount) {
        strlcpy(hintBuf, "Enter to save \xC2\xB7 Esc to cancel", sizeof(hintBuf));
        hintAccent = YES;
    }

    if (hintBuf[0] != '\0') {
        [self drawText:hintBuf
               atPoint:NSMakePoint(9.0, footY)
                  font:hintAccent ? ctFootBold : ctFoot
                 color:hintAccent ? accent : footHint
              outWidth:NULL];
    } else {
        [self drawText:_currentVersion atPoint:NSMakePoint(9.0, footY) font:ctFoot color:footMuted outWidth:NULL];

        char statusLabel[32];
        CTFontRef rightFont = ctFoot;
        CGColorRef rightColor = (_hoveredHit == 4) ? footHover : footMuted;

        if (_updateState == UpdateCheckStateAvailable && _latestVersion[0] != '\0') {
            snprintf(statusLabel, sizeof(statusLabel), "Update %s \xE2\x86\x91", _latestVersion); // ↑
            rightFont = ctFootBold;
            rightColor = accent;
            if (_hoveredHit == 4) {
                CGPathRef hp = CGPathCreateWithRoundedRect(CGRectMake(130.0, 5.0, 96.0, 16.0), 5.0, 5.0, NULL);
                CGContextSetRGBFillColor(ctx, 0.04, 0.52, 1.0, isDark ? 0.16 : 0.10);
                CGContextAddPath(ctx, hp);
                CGContextFillPath(ctx);
                CGPathRelease(hp);
            }
        } else if (_updateState == UpdateCheckStateChecking) {
            strlcpy(statusLabel, "Checking...", sizeof(statusLabel));
            rightColor = footMuted;
        } else if (_updateState == UpdateCheckStateUpToDate) {
            strlcpy(statusLabel, "Up to date", sizeof(statusLabel));
            rightColor = (_hoveredHit == 4) ? footHover : footGreen;
        } else if (_updateState == UpdateCheckStateOffline) {
            strlcpy(statusLabel, "Check failed", sizeof(statusLabel));
        } else {
            strlcpy(statusLabel, "Check updates", sizeof(statusLabel));
        }

        CFStringRef rs = CFStringCreateWithCString(kCFAllocatorDefault, statusLabel, kCFStringEncodingUTF8);
        const void *rkeys[2] = { kCTFontAttributeName, kCTForegroundColorAttributeName };
        const void *rvals[2] = { rightFont, rightColor };
        CFDictionaryRef rattrs = CFDictionaryCreate(kCFAllocatorDefault, rkeys, rvals, 2,
                                                    &kCFTypeDictionaryKeyCallBacks,
                                                    &kCFTypeDictionaryValueCallBacks);
        CFAttributedStringRef rastr = CFAttributedStringCreate(kCFAllocatorDefault, rs, rattrs);
        CTLineRef rline = CTLineCreateWithAttributedString(rastr);
        double rtw = CTLineGetTypographicBounds(rline, NULL, NULL, NULL);
        CGContextSetTextPosition(ctx, 223.0 - ceil(rtw), footY);
        CTLineDraw(rline, ctx);
        CFRelease(rline);
        CFRelease(rastr);
        CFRelease(rattrs);
        CFRelease(rs);
    }

    CGColorRelease(footMuted);
    CGColorRelease(footHint);
    CGColorRelease(footHover);
    CGColorRelease(footGreen);
    CGColorRelease(presetFg);
    CGColorRelease(fg);
    CGColorRelease(muted);
    CGColorRelease(accent);
    CGColorRelease(iconDim);
    CGColorRelease(iconNormal);
    CGColorRelease(iconHover);
    CGColorRelease(iconRed);
}

- (int)hitTestPoint:(NSPoint)p {
    if (NSPointInRect(p, kPauseRect)) return 1;
    if (NSPointInRect(p, kResetRect)) return 2;
    if (NSPointInRect(p, kQuitRect)) return 3;
    if (NSPointInRect(p, kUpdateRect)) return 4;
    if (NSPointInRect(p, kLoginRect)) return 5;
    for (int i = 0; i < kPresetCount; i++) {
        if (NSPointInRect(p, preset_rect_at(i))) return 10 + i;
    }
    return 0;
}

- (void)updateHoverForEvent:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    int next = [self hitTestPoint:p];
    if (next != _hoveredHit) {
        _hoveredHit = next;
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseMoved:(NSEvent *)event {
    [self updateHoverForEvent:event];
}

- (void)mouseEntered:(NSEvent *)event {
    [self updateHoverForEvent:event];
}

- (void)mouseExited:(NSEvent *)event {
    if (_hoveredHit != 0) {
        _hoveredHit = 0;
        [self setNeedsDisplay:YES];
    }
}

- (void)keyDown:(NSEvent *)event {
    unsigned short code = event.keyCode;
    NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;

    if (code == 53) { // Esc
        if (_editingPresetIndex >= 0) {
            _editingPresetIndex = -1;
            _len = 0;
            _buf[0] = '\0';
            _errorFlash = NO;
            [self setNeedsDisplay:YES];
            return;
        }
        [self.delegate inputViewDidCancel];
        return;
    }
    if (code == 36 || code == 76) { // Return / Keypad Enter
        if (_editingPresetIndex >= 0) {
            int sec = parse_time_seconds(_buf);
            if (sec <= 0) {
                [self flashError];
                return;
            }
            int idx = _editingPresetIndex;
            _editingPresetIndex = -1;
            _len = 0;
            _buf[0] = '\0';
            _errorFlash = NO;
            [self.delegate inputViewDidSavePresetAtIndex:idx seconds:sec];
            return;
        }
        [self.delegate inputViewDidSubmitText:_buf];
        return;
    }
    if (code == 51) { // Backspace (⌘⌫ clears entire input)
        if (_len > 0) {
            if (mods & NSEventModifierFlagCommand) {
                _len = 0;
                _buf[0] = '\0';
            } else {
                _buf[--_len] = '\0';
            }
            _errorFlash = NO;
            [self setNeedsDisplay:YES];
        }
        return;
    }

    if (mods & NSEventModifierFlagCommand) {
        NSString *cmdChars = event.charactersIgnoringModifiers;
        if (cmdChars.length == 0) return;
        unichar cch = [cmdChars characterAtIndex:0];
        if (cch == 'q' || cch == 'Q') { [self.delegate inputViewDidRequestQuit]; return; }
        if (cch == 'r' || cch == 'R') { [self.delegate inputViewDidRequestReset]; return; }
        if (cch == 'w' || cch == 'W') { [self.delegate inputViewDidCancel]; return; }
        if (cch == 'v' || cch == 'V') {
            NSString *clip = [[NSPasteboard generalPasteboard] stringForType:NSPasteboardTypeString];
            char clean[16];
            int n = sanitize_pasted_input(clip ? [clip UTF8String] : NULL, (_editingPresetIndex >= 0), clean);
            if (n > 0) {
                memcpy(_buf, clean, (size_t)n + 1);
                _len = n;
                _errorFlash = NO;
                [self setNeedsDisplay:YES];
            } else {
                [self flashError];
            }
            return;
        }
        return;
    }
    if (mods & NSEventModifierFlagControl) return;

    // Use event.characters so Option-composed '@' works on non-US keyboards (e.g. Turkish Q Option+Q)
    NSString *chars = event.characters;
    if (chars.length == 0) return;
    unichar ch = [chars characterAtIndex:0];

    if (_len == 0 && _editingPresetIndex < 0) {
        if (!(mods & NSEventModifierFlagOption)) {
            if (ch == ' ') { [self.delegate inputViewDidTogglePause]; return; }
            if (ch == 'q' || ch == 'Q') { [self.delegate inputViewDidRequestQuit]; return; }
            if (ch == 'r' || ch == 'R') { [self.delegate inputViewDidRequestReset]; return; }
            if ((ch == 'l' || ch == 'L') && _launchAtLoginState != LaunchAtLoginStateUnavailable) {
                [self.delegate inputViewDidToggleLaunchAtLogin];
                return;
            }
        }
        if (ch == '+' || ch == '-' || ch == '@') {
            _buf[_len++] = (char)ch;
            _buf[_len] = '\0';
            _errorFlash = NO;
            [self setNeedsDisplay:YES];
            return;
        }
    }

    if (_len < 15) {
        BOOL allow = NO;
        if (_len > 0 && _buf[0] == '@') {
            allow = ((ch >= '0' && ch <= '9') || ch == ':' || ch == ' ' ||
                     ch == 'a' || ch == 'A' || ch == 'p' || ch == 'P' ||
                     ch == 'm' || ch == 'M');
        } else {
            allow = ((ch >= '0' && ch <= '9') || ch == ':' || ch == '.' || ch == ' ' ||
                     ch == 's' || ch == 'S' || ch == 'm' || ch == 'M' ||
                     ch == 'h' || ch == 'H');
        }
        if (allow) {
            _buf[_len++] = (char)tolower((int)ch);
            _buf[_len] = '\0';
            _errorFlash = NO;
            [self setNeedsDisplay:YES];
        }
    }
}

- (void)handleSecondaryClickAtPoint:(NSPoint)p {
    int hit = [self hitTestPoint:p];
    if (hit == 2) {
        _editingPresetIndex = -1;
        _len = 0;
        _buf[0] = '\0';
        _errorFlash = NO;
        [self.delegate inputViewDidResetPresets];
        return;
    }
    if (hit >= 10 && hit < 10 + kPresetCount) {
        int idx = hit - 10;
        if (_len == 0) {
            // Toggle inline edit mode for this pill
            _editingPresetIndex = (_editingPresetIndex == idx) ? -1 : idx;
            _errorFlash = NO;
            [self setNeedsDisplay:YES];
            return;
        }
        int sec = parse_time_seconds(_buf);
        if (sec <= 0) {
            [self flashError];
            return;
        }
        _editingPresetIndex = -1;
        _len = 0;
        _buf[0] = '\0';
        _errorFlash = NO;
        [self.delegate inputViewDidSavePresetAtIndex:idx seconds:sec];
    }
}

- (void)rightMouseDown:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    [self handleSecondaryClickAtPoint:p];
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (event.modifierFlags & (NSEventModifierFlagOption | NSEventModifierFlagControl)) {
        [self handleSecondaryClickAtPoint:p];
        return;
    }
    int hit = [self hitTestPoint:p];
    if (hit == 1) {
        [self.delegate inputViewDidTogglePause];
    } else if (hit == 2) {
        [self.delegate inputViewDidRequestReset];
    } else if (hit == 3) {
        [self.delegate inputViewDidRequestQuit];
    } else if (hit == 4) {
        [self.delegate inputViewDidRequestUpdateAction];
    } else if (hit == 5) {
        if (_launchAtLoginState != LaunchAtLoginStateUnavailable) {
            [self.delegate inputViewDidToggleLaunchAtLogin];
        }
    } else if (hit >= 10 && hit < 10 + kPresetCount) {
        _editingPresetIndex = -1;
        [self.delegate inputViewDidSubmitSeconds:_presetSeconds[hit - 10]];
    }
}

@end

// -----------------------------------------------------------------------------
// AppDelegate: adaptive one-shot dispatch timer + ephemeral panel lifecycle
// -----------------------------------------------------------------------------

@interface AppDelegate : NSObject <NSApplicationDelegate, NSWindowDelegate, InputViewDelegate>
@end

@implementation AppDelegate {
    NSStatusItem *_statusItem;
    TimerDisplayView *_displayView;
    KeyPanel *_panel;
    id _globalClickMonitor;
    NSString *_pendingURLString;
    BOOL _panelBecameKey;
    double _lastAutoCloseMonotonic;
    NSPoint _lastAutoCloseMouse;
    dispatch_source_t _timer;
    dispatch_source_t _popoverTimer;
    double _endMonotonic;
    double _totalDurationSeconds;
    double _pausedRemaining;
    int _lastDurationSeconds;
    int _presetSeconds[4];
    TimerVisualState _state;
    LaunchAtLoginState _launchAtLoginState;
    char _currentVersion[16];
    char _latestVersion[16];
    char _lastA11y[48];
    UpdateCheckState _updateState;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    NSString *ver = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    if (ver.length > 0 && ver.length < 14) {
        snprintf(_currentVersion, sizeof(_currentVersion), "v%s", [ver UTF8String]);
    } else {
        strlcpy(_currentVersion, "v1.5.0", sizeof(_currentVersion));
    }
    _latestVersion[0] = '\0';
    _lastA11y[0] = '\0';
    _launchAtLoginState = LaunchAtLoginStateUnavailable;
    _updateState = UpdateCheckStateIdle;
    _lastAutoCloseMonotonic = 0.0;
    _lastAutoCloseMouse = NSZeroPoint;

    NSString *savedPresets = [[NSUserDefaults standardUserDefaults] stringForKey:@"PresetSeconds"];
    parse_presets_csv(savedPresets ? [savedPresets UTF8String] : NULL, _presetSeconds);

    _statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:48.0];
    NSStatusBarButton *btn = _statusItem.button;
    btn.title = @"";
    btn.target = self;
    btn.action = @selector(handleStatusItemClick:);
    [btn sendActionOn:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown];

    _displayView = [[TimerDisplayView alloc] initWithFrame:btn.bounds];
    _displayView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [btn addSubview:_displayView];
    _state = TimerVisualStateIdle;
    if (![self restoreTimerState]) {
        [_displayView setDisplayText:"00:00" length:5 isRed:NO];
        [self updateAccessibilityWithText:"00:00"];
    }

    // Re-sync countdown immediately when Mac wakes from sleep / lid open or system clock jumps
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                           selector:@selector(systemDidWake:)
                                                               name:NSWorkspaceDidWakeNotification
                                                             object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(systemClockDidChange:)
                                                 name:NSSystemClockDidChangeNotification
                                               object:nil];

    // Return fragmented AppKit startup heap pages to the OS after launch settles
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        malloc_zone_pressure_relief(NULL, 0);
    });

    // Silent one-shot out-of-process update check 3s after launch (zero CFNetwork in RAM)
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self checkForUpdatesInteractive:NO];
    });

    if (_pendingURLString) {
        NSString *pending = _pendingURLString;
        _pendingURLString = nil;
        [self handleURLString:pending];
    }
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    if (_state == TimerVisualStateFinished) {
        [self resetToIdle];
    }
    if (!_panel) {
        _lastAutoCloseMonotonic = 0.0;
        [self toggleInputPanel:nil];
    }
    return NO;
}

- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls {
    NSString *lastValid = nil;
    for (NSURL *u in urls) {
        if (u.absoluteString.length > 0) {
            lastValid = u.absoluteString;
        }
    }
    if (!lastValid) return;
    if (!_statusItem) {
        _pendingURLString = lastValid;
        return;
    }
    [self handleURLString:lastValid];
}

- (void)handleURLString:(NSString *)urlString {
    if (!urlString) return;
    time_t nowT = time(NULL);
    struct tm lt;
    int nowH = 0, nowM = 0, nowS = 0;
    if (localtime_r(&nowT, &lt)) {
        nowH = lt.tm_hour;
        nowM = lt.tm_min;
        nowS = lt.tm_sec;
    }
    BasicTimerURLAction action = BTURLActionNone;
    int val = 0;
    if (!parse_url_command([urlString UTF8String], nowH, nowM, nowS, &action, &val)) {
        return;
    }
    switch (action) {
        case BTURLActionStart:
            [self closeInputPanel];
            [self startTimerWithSeconds:val];
            break;
        case BTURLActionAdjust:
            [self closeInputPanel];
            [self adjustTimerBySeconds:val];
            break;
        case BTURLActionPause:
            if (_state == TimerVisualStateRunning) {
                [self closeInputPanel];
                [self togglePauseResume];
            }
            break;
        case BTURLActionResume:
            if (_state == TimerVisualStatePaused) {
                [self closeInputPanel];
                [self togglePauseResume];
            }
            break;
        case BTURLActionToggle:
            [self closeInputPanel];
            [self togglePauseResume];
            break;
        case BTURLActionReset:
            [self closeInputPanel];
            [self resetToIdle];
            break;
        case BTURLActionOpen:
            if (_state == TimerVisualStateFinished) {
                [self resetToIdle];
            }
            if (!_panel) {
                _lastAutoCloseMonotonic = 0.0;
                [self toggleInputPanel:nil];
            }
            break;
        case BTURLActionNone:
            break;
    }
}

- (void)systemDidWake:(NSNotification *)notification {
    if (_state == TimerVisualStateRunning) {
        [self updateAndSchedule];
    }
}

- (void)systemClockDidChange:(NSNotification *)notification {
    if (_state == TimerVisualStateRunning) {
        [self updateAndSchedule];
        [self saveTimerState];
    }
}

- (void)saveTimerState {
    int persistState = (_state == TimerVisualStateFinished) ? TimerVisualStateIdle : _state;
    double endEpoch = 0.0;
    double totalDur = 0.0;
    double pausedRem = 0.0;
    if (persistState == TimerVisualStateRunning) {
        double rem = MAX(0.0, _endMonotonic - monotonic_now_seconds());
        endEpoch = realtime_now_seconds() + rem;
        totalDur = _totalDurationSeconds;
    } else if (persistState == TimerVisualStatePaused) {
        totalDur = _totalDurationSeconds;
        pausedRem = _pausedRemaining;
    }
    char csv[128];
    format_timer_state_csv(persistState, endEpoch, totalDur, pausedRem, _lastDurationSeconds, csv);
    [[NSUserDefaults standardUserDefaults] setObject:[NSString stringWithUTF8String:csv] forKey:@"TimerState"];
}

- (BOOL)restoreTimerState {
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:@"TimerState"];
    if (!saved) return NO;
    int st = 0, lastDur = 0;
    double endEpoch = 0.0, totalDur = 0.0, pausedRem = 0.0;
    if (!parse_timer_state_csv([saved UTF8String], &st, &endEpoch, &totalDur, &pausedRem, &lastDur)) {
        return NO;
    }
    _lastDurationSeconds = lastDur;
    if (st == TimerVisualStateRunning) {
        double rem = endEpoch - realtime_now_seconds();
        if (rem > 0.5 && rem <= (double)kMaxTimerSeconds) {
            _totalDurationSeconds = (totalDur >= rem) ? totalDur : rem;
            _pausedRemaining = 0;
            _endMonotonic = monotonic_now_seconds() + rem;
            _state = TimerVisualStateRunning;
            [_displayView setPausedDimmed:NO];
            [self updateAndSchedule];
            return YES;
        }
        // Expired while app was closed: stay cleanly idle and clear stale running state
        _state = TimerVisualStateIdle;
        [self saveTimerState];
        return NO;
    }
    if (st == TimerVisualStatePaused && pausedRem > 0.5 && pausedRem <= (double)kMaxTimerSeconds) {
        _totalDurationSeconds = (totalDur >= pausedRem) ? totalDur : pausedRem;
        _pausedRemaining = pausedRem;
        _state = TimerVisualStatePaused;
        int remSec = (int)ceil(_pausedRemaining - 0.05);
        char text[8];
        int len = format_adaptive_time(remSec, text);
        CGFloat targetWidth = status_width_for_text(text, len);
        if (_statusItem.length != targetWidth) _statusItem.length = targetWidth;
        [_displayView setPausedDimmed:YES];
        [_displayView setDisplayText:text length:len isRed:NO];
        [_displayView setProgress:(_totalDurationSeconds > 0.0 ? (CGFloat)(_pausedRemaining / _totalDurationSeconds) : -1.0)];
        [self updateAccessibilityWithText:text];
        return YES;
    }
    return NO;
}

- (void)updateAccessibilityWithText:(const char *)text {
    if (!_statusItem.button || !text) return;
    char buf[48];
    if (_state == TimerVisualStateFinished) {
        strlcpy(buf, "BasicTimer finished, 00:00", sizeof(buf));
    } else if (_state == TimerVisualStatePaused) {
        snprintf(buf, sizeof(buf), "BasicTimer paused, %s", text);
    } else if (_state == TimerVisualStateRunning) {
        snprintf(buf, sizeof(buf), "BasicTimer %s remaining", text);
    } else {
        strlcpy(buf, "BasicTimer idle", sizeof(buf));
    }
    if (strcmp(buf, _lastA11y) == 0) return;
    strlcpy(_lastA11y, buf, sizeof(_lastA11y));
    _statusItem.button.accessibilityTitle = [NSString stringWithUTF8String:buf];
}

- (void)checkForUpdatesInteractive:(BOOL)interactive {
    if (_updateState == UpdateCheckStateChecking) return;
    if (interactive) {
        _updateState = UpdateCheckStateChecking;
        if ([_panel.contentView isKindOfClass:[InputView class]]) {
            [(InputView *)_panel.contentView updateFooterState:_updateState latestVersion:_latestVersion];
        }
    }

    typedef struct { char s[16]; } VerStr;
    VerStr curCopy = {{0}};
    strlcpy(curCopy.s, _currentVersion, sizeof(curCopy.s));

    __weak AppDelegate *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_BACKGROUND, 0), ^{
        VerStr foundTag = {{0}};
        BOOL ok = fetch_latest_version_sync(foundTag.s);
        BOOL newer = ok && is_version_newer(foundTag.s, curCopy.s);

        dispatch_async(dispatch_get_main_queue(), ^{
            AppDelegate *strongSelf = weakSelf;
            if (!strongSelf) return;
            if (newer) {
                strlcpy(strongSelf->_latestVersion, foundTag.s, sizeof(strongSelf->_latestVersion));
                strongSelf->_updateState = UpdateCheckStateAvailable;
            } else if (ok) {
                strongSelf->_latestVersion[0] = '\0';
                strongSelf->_updateState = interactive ? UpdateCheckStateUpToDate : UpdateCheckStateIdle;
            } else {
                strongSelf->_updateState = interactive ? UpdateCheckStateOffline : UpdateCheckStateIdle;
            }
            if ([strongSelf->_panel.contentView isKindOfClass:[InputView class]]) {
                [(InputView *)strongSelf->_panel.contentView updateFooterState:strongSelf->_updateState
                                                                 latestVersion:strongSelf->_latestVersion];
            }
            // Reclaim transient worker-thread heap pages left over from the update check
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(200 * NSEC_PER_MSEC)),
                           dispatch_get_main_queue(), ^{
                malloc_zone_pressure_relief(NULL, 0);
            });
        });
    });
}

- (void)handleStatusItemClick:(id)sender {
    NSEvent *ev = [NSApp currentEvent];
    BOOL isQuick = ev && (ev.type == NSEventTypeRightMouseDown ||
                          ev.type == NSEventTypeRightMouseUp ||
                          (ev.modifierFlags & (NSEventModifierFlagOption | NSEventModifierFlagControl)));
    if (isQuick) {
        if (_state == TimerVisualStateRunning || _state == TimerVisualStatePaused) {
            _lastAutoCloseMonotonic = 0.0;
            [self closeInputPanel];
            [self togglePauseResume];
        } else if (_state == TimerVisualStateFinished) {
            _lastAutoCloseMonotonic = 0.0;
            [self closeInputPanel];
            [self resetToIdle];
        } else {
            [self toggleInputPanel:sender];
        }
        return;
    }
    if (_state == TimerVisualStateFinished) {
        [self resetToIdle];
    }
    [self toggleInputPanel:sender];
}

- (void)autoCloseInputPanel {
    if (!_panel) return;
    _lastAutoCloseMonotonic = monotonic_now_seconds();
    _lastAutoCloseMouse = [NSEvent mouseLocation];
    [self closeInputPanel];
}

- (void)toggleInputPanel:(id)sender {
    if (_panel) {
        _lastAutoCloseMonotonic = 0.0;
        [self closeInputPanel];
        return;
    }
    if (_lastAutoCloseMonotonic > 0.0) {
        double dt = monotonic_now_seconds() - _lastAutoCloseMonotonic;
        NSPoint mouse = [NSEvent mouseLocation];
        _lastAutoCloseMonotonic = 0.0;
        if (dt < 0.30 &&
            fabs(mouse.x - _lastAutoCloseMouse.x) <= 16.0 &&
            fabs(mouse.y - _lastAutoCloseMouse.y) <= 16.0) {
            return; // Same menubar click just dismissed the popover
        }
    }

    NSStatusBarButton *btn = _statusItem.button;
    NSPoint mouse = [NSEvent mouseLocation];

    NSScreen *screen = nil;
    for (NSScreen *s in [NSScreen screens]) {
        if (NSPointInRect(mouse, s.frame)) {
            screen = s;
            break;
        }
    }
    if (!screen) screen = btn.window.screen ?: [NSScreen mainScreen];

    NSRect vf = screen ? screen.visibleFrame : NSMakeRect(0, 0, 1440, 875);
    CGFloat w = 232.0, h = 119.0;

    NSRect btnScreenRect = btn.window ? [btn.window convertRectToScreen:[btn convertRect:btn.bounds toView:nil]] : NSZeroRect;
    CGFloat x, y;
    if (btnScreenRect.size.width > 0 &&
        screen &&
        NSIntersectsRect(btnScreenRect, screen.frame) &&
        btnScreenRect.origin.y >= NSMaxY(vf) - 40.0) {
        x = NSMidX(btnScreenRect) - w * 0.5;
        y = NSMinY(btnScreenRect) - h - 4.0;
    } else {
        x = mouse.x - w * 0.5;
        y = NSMaxY(vf) - h - 4.0;
    }

    if (x + w > NSMaxX(vf) - 4.0) x = NSMaxX(vf) - w - 4.0;
    if (x < vf.origin.x + 4.0) x = vf.origin.x + 4.0;
    if (y + h > NSMaxY(vf) - 2.0) y = NSMaxY(vf) - h - 2.0;
    if (y < vf.origin.y + 4.0) y = vf.origin.y + 4.0;

    KeyPanel *panel = [[KeyPanel alloc] initWithContentRect:NSMakeRect(x, y, w, h)
                                                  styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    panel.level = NSPopUpMenuWindowLevel;
    panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                               NSWindowCollectionBehaviorTransient |
                               NSWindowCollectionBehaviorFullScreenAuxiliary;
    panel.hidesOnDeactivate = NO;
    panel.becomesKeyOnlyIfNeeded = NO;
    panel.opaque = NO;
    panel.backgroundColor = [NSColor clearColor];
    panel.hasShadow = YES;
    panel.acceptsMouseMovedEvents = YES;
    panel.releasedWhenClosed = NO;

    char peek[32] = "";
    int remForPeek = 0;
    if (_state == TimerVisualStateRunning) {
        remForPeek = (int)ceil(MAX(0.0, _endMonotonic - monotonic_now_seconds()) - 0.05);
        if (remForPeek < 0) remForPeek = 0;
        format_exact_peek(remForPeek, "left", peek);
    } else if (_state == TimerVisualStatePaused) {
        remForPeek = (int)ceil(MAX(0.0, _pausedRemaining) - 0.05);
        if (remForPeek < 0) remForPeek = 0;
        format_exact_peek(remForPeek, "paused", peek);
    } else if (_state == TimerVisualStateFinished) {
        strlcpy(peek, "Finished", sizeof(peek));
    }

    if (_updateState == UpdateCheckStateUpToDate || _updateState == UpdateCheckStateOffline) {
        _updateState = UpdateCheckStateIdle;
    }

    [self refreshLaunchAtLoginState];

    InputView *iv = [[InputView alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
    iv.delegate = self;
    [iv configurePlaceholder:peek
                       state:_state
            remainingSeconds:remForPeek
                lastDuration:_lastDurationSeconds
               presetSeconds:_presetSeconds
          launchAtLoginState:_launchAtLoginState
              currentVersion:_currentVersion
                 updateState:_updateState
               latestVersion:_latestVersion];
    panel.contentView = iv;

    _panel = panel;
    _panelBecameKey = NO;
    panel.delegate = self;

    #pragma clang diagnostic push
    #pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [NSApp activateIgnoringOtherApps:YES];
    #pragma clang diagnostic pop
    [panel orderFrontRegardless];
    [panel makeKeyAndOrderFront:nil];
    [panel makeFirstResponder:iv];

    __weak AppDelegate *weakSelf = self;
    _globalClickMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown)
                                                                 handler:^(NSEvent *e) {
        [weakSelf autoCloseInputPanel];
    }];

    // Live 1s exact MM:SS peek ONLY while the popover is open and timer is running
    if (_state == TimerVisualStateRunning) {
        double remNow = MAX(0.0, _endMonotonic - monotonic_now_seconds());
        double firstDelay = remNow - floor(remNow);
        if (firstDelay < 0.05) firstDelay += 1.0;
        dispatch_source_t pt = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_timer(pt,
                                  dispatch_time(DISPATCH_TIME_NOW, (int64_t)(firstDelay * (double)NSEC_PER_SEC)),
                                  (uint64_t)(1 * NSEC_PER_SEC),
                                  (uint64_t)(50 * NSEC_PER_MSEC));
        dispatch_source_set_event_handler(pt, ^{
            AppDelegate *s = weakSelf;
            if (!s || !s->_panel || s->_state != TimerVisualStateRunning) return;
            int remSec = (int)ceil(MAX(0.0, s->_endMonotonic - monotonic_now_seconds()) - 0.05);
            if (remSec < 0) remSec = 0;
            char livePeek[32];
            format_exact_peek(remSec, "left", livePeek);
            if ([s->_panel.contentView isKindOfClass:[InputView class]]) {
                [(InputView *)s->_panel.contentView updatePlaceholder:livePeek remainingSeconds:remSec];
            }
        });
        _popoverTimer = pt;
        dispatch_resume(pt);
    }
}

- (void)closeInputPanel {
    if (_popoverTimer) {
        dispatch_source_cancel(_popoverTimer);
        _popoverTimer = nil;
    }
    if (!_panel) return;
    if (_globalClickMonitor) {
        [NSEvent removeMonitor:_globalClickMonitor];
        _globalClickMonitor = nil;
    }
    KeyPanel *p = _panel;
    _panel = nil;
    _panelBecameKey = NO;
    p.delegate = nil;
    [p orderOut:nil];
    p.contentView = nil;
    [p close];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(350 * NSEC_PER_MSEC)),
                   dispatch_get_main_queue(), ^{
        malloc_zone_pressure_relief(NULL, 0);
    });
}

- (void)windowDidBecomeKey:(NSNotification *)notification {
    _panelBecameKey = YES;
}

- (void)windowDidResignKey:(NSNotification *)notification {
    if (_panelBecameKey) {
        [self autoCloseInputPanel];
    }
}

- (void)inputViewDidSubmitText:(const char *)text {
    if (text && text[0] == '@') {
        int seconds = parse_target_time_now(text);
        if (seconds <= 0) {
            if ([_panel.contentView isKindOfClass:[InputView class]]) {
                [(InputView *)_panel.contentView flashError];
            }
            return;
        }
        [self closeInputPanel];
        [self startTimerWithSeconds:seconds];
        return;
    }

    if (text && (text[0] == '+' || text[0] == '-')) {
        int sign = (text[0] == '-') ? -1 : 1;
        int deltaSec = parse_time_seconds(text + 1);
        if (deltaSec <= 0 ||
            (sign < 0 && _state != TimerVisualStateRunning && _state != TimerVisualStatePaused)) {
            if ([_panel.contentView isKindOfClass:[InputView class]]) {
                [(InputView *)_panel.contentView flashError];
            }
            return;
        }
        [self closeInputPanel];
        [self adjustTimerBySeconds:(sign * deltaSec)];
        return;
    }

    int seconds = parse_time_seconds(text);
    if (seconds <= 0) {
        if ([_panel.contentView isKindOfClass:[InputView class]]) {
            [(InputView *)_panel.contentView flashError];
        }
        return;
    }
    [self closeInputPanel];
    [self startTimerWithSeconds:seconds];
}

- (void)inputViewDidSubmitSeconds:(int)seconds {
    [self closeInputPanel];
    [self startTimerWithSeconds:seconds];
}

- (void)inputViewDidSavePresetAtIndex:(int)index seconds:(int)seconds {
    if (index < 0 || index >= kPresetCount || seconds < 1 || seconds > kMaxTimerSeconds) return;
    _presetSeconds[index] = seconds;
    char csv[64];
    format_presets_csv(_presetSeconds, csv);
    [[NSUserDefaults standardUserDefaults] setObject:[NSString stringWithUTF8String:csv] forKey:@"PresetSeconds"];
    if ([_panel.contentView isKindOfClass:[InputView class]]) {
        [(InputView *)_panel.contentView updatePresets:_presetSeconds flashIndex:index];
    }
}

- (void)inputViewDidResetPresets {
    for (int i = 0; i < kPresetCount; i++) _presetSeconds[i] = kDefaultPresetSeconds[i];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"PresetSeconds"];
    if ([_panel.contentView isKindOfClass:[InputView class]]) {
        [(InputView *)_panel.contentView updatePresets:_presetSeconds flashIndex:-2];
    }
}

- (void)inputViewDidTogglePause {
    [self closeInputPanel];
    [self togglePauseResume];
}

- (void)inputViewDidRequestReset {
    [self closeInputPanel];
    [self resetToIdle];
}

- (void)inputViewDidRequestQuit {
    [self closeInputPanel];
    [self stopTimer];
    [NSApp terminate:nil];
}

- (void)refreshLaunchAtLoginState {
    BOOL isApp = ([[[NSBundle mainBundle] bundleURL].pathExtension caseInsensitiveCompare:@"app"] == NSOrderedSame);
    if (!isApp) {
        _launchAtLoginState = LaunchAtLoginStateUnavailable;
        return;
    }
    if (@available(macOS 13.0, *)) {
        SMAppServiceStatus st = [SMAppService mainAppService].status;
        _launchAtLoginState = launch_login_state_from_sm_status(YES, (int)st);
    } else {
        _launchAtLoginState = LaunchAtLoginStateUnavailable;
    }
}

- (void)inputViewDidToggleLaunchAtLogin {
    if (@available(macOS 13.0, *)) {
        BOOL isApp = ([[[NSBundle mainBundle] bundleURL].pathExtension caseInsensitiveCompare:@"app"] == NSOrderedSame);
        if (!isApp) return;

        SMAppService *svc = [SMAppService mainAppService];
        SMAppServiceStatus st = svc.status;
        BOOL openSettings = NO;

        if (st == SMAppServiceStatusEnabled) {
            [svc unregisterAndReturnError:nil];
        } else if (st == SMAppServiceStatusRequiresApproval) {
            openSettings = YES;
        } else {
            NSError *err = nil;
            if (![svc registerAndReturnError:&err] && svc.status == SMAppServiceStatusRequiresApproval) {
                openSettings = YES;
            }
        }

        [self refreshLaunchAtLoginState];
        if (openSettings) {
            [self closeInputPanel];
            [SMAppService openSystemSettingsLoginItems];
        } else if ([_panel.contentView isKindOfClass:[InputView class]]) {
            [(InputView *)_panel.contentView updateLaunchAtLoginState:_launchAtLoginState];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(200 * NSEC_PER_MSEC)),
                           dispatch_get_main_queue(), ^{
                malloc_zone_pressure_relief(NULL, 0);
            });
        }
    }
}

- (void)inputViewDidRequestUpdateAction {
    if (_updateState == UpdateCheckStateAvailable) {
        [self closeInputPanel];
        NSURL *url = [NSURL URLWithString:[NSString stringWithUTF8String:kReleasesLatestURL]];
        if (url) {
            [[NSWorkspace sharedWorkspace] openURL:url];
        }
    } else {
        [self checkForUpdatesInteractive:YES];
    }
}

- (void)inputViewDidCancel {
    [self closeInputPanel];
}

- (void)resetToIdle {
    [self stopTimer];
    _state = TimerVisualStateIdle;
    _pausedRemaining = 0;
    _totalDurationSeconds = 0;
    [_displayView setPausedDimmed:NO];
    [_displayView setProgress:-1.0];
    if (_statusItem.length != 48.0) _statusItem.length = 48.0;
    [_displayView setDisplayText:"00:00" length:5 isRed:NO];
    [self updateAccessibilityWithText:"00:00"];
    [self saveTimerState];
}

- (void)togglePauseResume {
    if (_state == TimerVisualStateRunning) {
        double rem = _endMonotonic - monotonic_now_seconds();
        if (rem <= 0.05) {
            [self updateAndSchedule];
            return;
        }
        [self stopTimer];
        _pausedRemaining = rem;
        _state = TimerVisualStatePaused;
        int remSec = (int)ceil(rem - 0.05);
        char text[8];
        int len = format_adaptive_time(remSec, text);
        CGFloat targetWidth = status_width_for_text(text, len);
        if (_statusItem.length != targetWidth) _statusItem.length = targetWidth;
        [_displayView setDisplayText:text length:len isRed:NO];
        [_displayView setProgress:(_totalDurationSeconds > 0.0 ? (CGFloat)(rem / _totalDurationSeconds) : -1.0)];
        [_displayView setPausedDimmed:YES];
        [self updateAccessibilityWithText:text];
        [self saveTimerState];
    } else if (_state == TimerVisualStatePaused) {
        _endMonotonic = monotonic_now_seconds() + _pausedRemaining;
        _pausedRemaining = 0;
        _state = TimerVisualStateRunning;
        [_displayView setPausedDimmed:NO];
        [self updateAndSchedule];
        [self saveTimerState];
    } else if (_lastDurationSeconds > 0) {
        [self startTimerWithSeconds:_lastDurationSeconds];
    }
}

- (void)adjustTimerBySeconds:(int)deltaSec {
    if (_state == TimerVisualStateRunning) {
        double now = monotonic_now_seconds();
        double newRem = (_endMonotonic - now) + (double)deltaSec;
        if (newRem > (double)kMaxTimerSeconds) newRem = (double)kMaxTimerSeconds;
        if (newRem > _totalDurationSeconds) _totalDurationSeconds = newRem;
        _endMonotonic = now + newRem;
        [self updateAndSchedule];
        [self saveTimerState];
    } else if (_state == TimerVisualStatePaused) {
        _pausedRemaining += (double)deltaSec;
        if (_pausedRemaining > (double)kMaxTimerSeconds) _pausedRemaining = (double)kMaxTimerSeconds;
        if (_pausedRemaining <= 0.05) {
            [self stopTimer];
            _state = TimerVisualStateFinished;
            _pausedRemaining = 0;
            _totalDurationSeconds = 0;
            [_displayView setPausedDimmed:NO];
            [_displayView setProgress:-1.0];
            if (_statusItem.length != 48.0) _statusItem.length = 48.0;
            [_displayView setDisplayText:"00:00" length:5 isRed:YES];
            [self updateAccessibilityWithText:"00:00"];
            [self saveTimerState];
            return;
        }
        if (_pausedRemaining > _totalDurationSeconds) _totalDurationSeconds = _pausedRemaining;
        int remSec = (int)ceil(_pausedRemaining - 0.05);
        char text[8];
        int len = format_adaptive_time(remSec, text);
        CGFloat targetWidth = status_width_for_text(text, len);
        if (_statusItem.length != targetWidth) _statusItem.length = targetWidth;
        [_displayView setDisplayText:text length:len isRed:NO];
        [_displayView setProgress:(_totalDurationSeconds > 0.0 ? (CGFloat)(_pausedRemaining / _totalDurationSeconds) : -1.0)];
        [self updateAccessibilityWithText:text];
        [self saveTimerState];
    } else if (deltaSec > 0) {
        int clamped = deltaSec > kMaxTimerSeconds ? kMaxTimerSeconds : deltaSec;
        [self startTimerWithSeconds:clamped];
    }
}

- (void)startTimerWithSeconds:(int)seconds {
    [self stopTimer];
    if (seconds > kMaxTimerSeconds) seconds = kMaxTimerSeconds;
    _lastDurationSeconds = seconds;
    _totalDurationSeconds = (double)seconds;
    _pausedRemaining = 0;
    _endMonotonic = monotonic_now_seconds() + (double)seconds;
    _state = TimerVisualStateRunning;
    [_displayView setPausedDimmed:NO];
    [self updateAndSchedule];
    [self saveTimerState];
}

- (void)stopTimer {
    if (_timer) {
        dispatch_source_cancel(_timer);
        _timer = nil;
    }
}

- (void)updateAndSchedule {
    if (_state != TimerVisualStateRunning) return;

    double now = monotonic_now_seconds();
    double rem = _endMonotonic - now;
    if (rem <= 0.05) {
        [self stopTimer];
        if (_popoverTimer) {
            dispatch_source_cancel(_popoverTimer);
            _popoverTimer = nil;
        }
        _state = TimerVisualStateFinished;
        _totalDurationSeconds = 0;
        [_displayView setPausedDimmed:NO];
        [_displayView setProgress:-1.0];
        if (_statusItem.length != 48.0) _statusItem.length = 48.0;
        [_displayView setDisplayText:"00:00" length:5 isRed:YES];
        [self updateAccessibilityWithText:"00:00"];
        [self saveTimerState];
        if ([_panel.contentView isKindOfClass:[InputView class]]) {
            [(InputView *)_panel.contentView updateTimerState:TimerVisualStateFinished
                                                  placeholder:"Finished"
                                             remainingSeconds:0
                                                 lastDuration:_lastDurationSeconds];
        }
        return;
    }

    int remSec = (int)ceil(rem - 0.05);
    char text[8];
    int len = format_adaptive_time(remSec, text);

    CGFloat targetWidth = status_width_for_text(text, len);
    if (_statusItem.length != targetWidth) {
        _statusItem.length = targetWidth;
    }
    [_displayView setDisplayText:text length:len isRed:NO];
    CGFloat progress = (_totalDurationSeconds > 0.0) ? (CGFloat)(rem / _totalDurationSeconds) : -1.0;
    [_displayView setProgress:progress];
    [self updateAccessibilityWithText:text];

    double nextBoundarySec;
    if (remSec > 60) {
        int mins = (remSec - 1) / 60;
        nextBoundarySec = (double)(mins * 60);
    } else {
        nextBoundarySec = (double)(remSec - 1);
    }

    double delay = rem - nextBoundarySec;
    if (delay < 0.05) delay = 0.05;

    uint64_t delayNs = (uint64_t)(delay * (double)NSEC_PER_SEC);
    uint64_t leewayNs = (delay >= 5.0) ? (500ULL * NSEC_PER_MSEC) : (100ULL * NSEC_PER_MSEC);
    dispatch_time_t fireAt = dispatch_walltime(NULL, (int64_t)delayNs);

    if (!_timer) {
        dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        __weak AppDelegate *weakSelf = self;
        dispatch_source_set_event_handler(t, ^{
            [weakSelf updateAndSchedule];
        });
        _timer = t;
        dispatch_source_set_timer(t, fireAt, DISPATCH_TIME_FOREVER, leewayNs);
        dispatch_resume(t);
    } else {
        dispatch_source_set_timer(_timer, fireAt, DISPATCH_TIME_FOREVER, leewayNs);
    }
}

@end

#ifndef BASICTIMER_TEST_HARNESS
int main(int argc, const char *argv[]) {
    // Zero-overhead POSIX single-instance lock in macOS private per-user temp dir
    char lockPath[320];
    build_lock_path(lockPath, sizeof(lockPath));
    int lockFd = open(lockPath, O_CREAT | O_RDWR | O_NOFOLLOW, 0600);
    if (lockFd >= 0 && flock(lockFd, LOCK_EX | LOCK_NB) != 0) {
        close(lockFd);
        return 0;
    }

    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        AppDelegate *delegate = [[AppDelegate alloc] init];
        app.delegate = delegate;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app run];
    }
    if (lockFd >= 0) close(lockFd);
    return 0;
}
#endif
