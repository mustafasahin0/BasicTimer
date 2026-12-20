#define BASICTIMER_TEST_HARNESS 1
#include "../BasicTimer.m"
#include <stdio.h>

static int gFailures = 0;

#define EXPECT_EQ_INT(expr, expected) do { \
    int _got = (expr); \
    int _exp = (expected); \
    if (_got != _exp) { \
        fprintf(stderr, "FAIL %s:%d: %s -> got %d, expected %d\n", __FILE__, __LINE__, #expr, _got, _exp); \
        gFailures++; \
    } \
} while (0)

#define EXPECT_EQ_STR(got, expected) do { \
    if (strcmp((got), (expected)) != 0) { \
        fprintf(stderr, "FAIL %s:%d: got \"%s\", expected \"%s\"\n", __FILE__, __LINE__, (got), (expected)); \
        gFailures++; \
    } \
} while (0)

#define EXPECT_TRUE(expr) do { \
    if (!(expr)) { \
        fprintf(stderr, "FAIL %s:%d: expected true: %s\n", __FILE__, __LINE__, #expr); \
        gFailures++; \
    } \
} while (0)

#define EXPECT_FALSE(expr) do { \
    if ((expr)) { \
        fprintf(stderr, "FAIL %s:%d: expected false: %s\n", __FILE__, __LINE__, #expr); \
        gFailures++; \
    } \
} while (0)

static void test_parse_time_seconds(void) {
    // Plain & decimal minutes
    EXPECT_EQ_INT(parse_time_seconds("5"), 300);
    EXPECT_EQ_INT(parse_time_seconds(" 15 "), 900);
    EXPECT_EQ_INT(parse_time_seconds("0.5"), 30);
    EXPECT_EQ_INT(parse_time_seconds(".5"), 30);

    // Single & compound units (including omitted trailing unit shorthands)
    EXPECT_EQ_INT(parse_time_seconds("45s"), 45);
    EXPECT_EQ_INT(parse_time_seconds("1m"), 60);
    EXPECT_EQ_INT(parse_time_seconds("1h"), 3600);
    EXPECT_EQ_INT(parse_time_seconds("1.5h"), 5400);
    EXPECT_EQ_INT(parse_time_seconds("1h30m"), 5400);
    EXPECT_EQ_INT(parse_time_seconds("1h30"), 5400);
    EXPECT_EQ_INT(parse_time_seconds("1h 30"), 5400);
    EXPECT_EQ_INT(parse_time_seconds("1m30s"), 90);
    EXPECT_EQ_INT(parse_time_seconds("1m30"), 90);
    EXPECT_EQ_INT(parse_time_seconds("2m 15"), 135);
    EXPECT_EQ_INT(parse_time_seconds("1h30m15"), 5415);
    EXPECT_EQ_INT(parse_time_seconds("1h 5m 30s"), 3930);
    EXPECT_EQ_INT(parse_time_seconds("2H15M"), 8100);
    EXPECT_EQ_INT(parse_time_seconds("0h45m"), 2700);

    // Colon syntax (including optional spaces around colons)
    EXPECT_EQ_INT(parse_time_seconds("1:30"), 90);
    EXPECT_EQ_INT(parse_time_seconds("1 : 30"), 90);
    EXPECT_EQ_INT(parse_time_seconds("1: 05 : 00"), 3900);
    EXPECT_EQ_INT(parse_time_seconds("0:45"), 45);
    EXPECT_EQ_INT(parse_time_seconds("1:05:00"), 3900);
    EXPECT_EQ_INT(parse_time_seconds("99:59:59"), kMaxTimerSeconds);
    EXPECT_EQ_INT(parse_time_seconds("99h59m59s"), kMaxTimerSeconds);

    // Bounds, overflow, and malformed rejections
    EXPECT_EQ_INT(parse_time_seconds(""), 0);
    EXPECT_EQ_INT(parse_time_seconds("   "), 0);
    EXPECT_EQ_INT(parse_time_seconds("0"), 0);
    EXPECT_EQ_INT(parse_time_seconds("0s"), 0);
    EXPECT_EQ_INT(parse_time_seconds("0:00"), 0);
    EXPECT_EQ_INT(parse_time_seconds("-5"), 0);
    EXPECT_EQ_INT(parse_time_seconds("+5"), 0);
    EXPECT_EQ_INT(parse_time_seconds("100h"), 0);
    EXPECT_EQ_INT(parse_time_seconds("100:00:00"), 0);
    EXPECT_EQ_INT(parse_time_seconds("99999999"), 0);
    EXPECT_EQ_INT(parse_time_seconds("1e5"), 0);
    EXPECT_EQ_INT(parse_time_seconds("0x10"), 0);
    EXPECT_EQ_INT(parse_time_seconds("nan"), 0);
    EXPECT_EQ_INT(parse_time_seconds("inf"), 0);
    EXPECT_EQ_INT(parse_time_seconds("1h2h"), 0);
    EXPECT_EQ_INT(parse_time_seconds("1h30x"), 0);
    EXPECT_EQ_INT(parse_time_seconds("30s10"), 0);
    EXPECT_EQ_INT(parse_time_seconds("1h 30 15"), 0);
    EXPECT_EQ_INT(parse_time_seconds("1 2:30"), 0);
    EXPECT_EQ_INT(parse_time_seconds(":30"), 0);
    EXPECT_EQ_INT(parse_time_seconds("1:"), 0);
    EXPECT_EQ_INT(parse_time_seconds("1:2:3:4"), 0);
}

static void test_target_time_parsing(void) {
    // 24-hour targets relative to 14:00:00
    EXPECT_EQ_INT(parse_target_time_seconds("@14:30", 14, 0, 0), 1800);
    EXPECT_EQ_INT(parse_target_time_seconds("@14:00:15", 14, 0, 0), 15);
    EXPECT_EQ_INT(parse_target_time_seconds("@15", 14, 0, 0), 3600);
    EXPECT_EQ_INT(parse_target_time_seconds("@0:30", 23, 30, 0), 3600); // Rolls past midnight
    EXPECT_EQ_INT(parse_target_time_seconds("@14:00", 14, 0, 0), 86400); // Exact now -> +24h
    EXPECT_EQ_INT(parse_target_time_seconds("@13:59", 14, 0, 0), 86340); // 1m earlier -> 23h59m

    // 12-hour am/pm targets
    EXPECT_EQ_INT(parse_target_time_seconds("@2:30pm", 14, 0, 0), 1800);
    EXPECT_EQ_INT(parse_target_time_seconds("@2:30 PM", 14, 0, 0), 1800);
    EXPECT_EQ_INT(parse_target_time_seconds("@3pm", 14, 0, 0), 3600);
    EXPECT_EQ_INT(parse_target_time_seconds("@12pm", 11, 30, 0), 1800);
    EXPECT_EQ_INT(parse_target_time_seconds("@12am", 23, 30, 0), 1800);
    EXPECT_EQ_INT(parse_target_time_seconds("@12:15am", 23, 45, 0), 1800);

    // Rejections
    EXPECT_EQ_INT(parse_target_time_seconds("@", 14, 0, 0), 0);
    EXPECT_EQ_INT(parse_target_time_seconds("@24:00", 14, 0, 0), 0);
    EXPECT_EQ_INT(parse_target_time_seconds("@25:00", 14, 0, 0), 0);
    EXPECT_EQ_INT(parse_target_time_seconds("@14:60", 14, 0, 0), 0);
    EXPECT_EQ_INT(parse_target_time_seconds("@14:3", 14, 0, 0), 0);
    EXPECT_EQ_INT(parse_target_time_seconds("@13pm", 14, 0, 0), 0);
    EXPECT_EQ_INT(parse_target_time_seconds("@0am", 14, 0, 0), 0);
    EXPECT_EQ_INT(parse_target_time_seconds("@14:30xyz", 14, 0, 0), 0);
}

static void test_timer_state_csv(void) {
    char csv[128];
    format_timer_state_csv(1, 1766201234.500, 1500.0, 0.0, 1500, csv);
    int st = -1, ld = -1;
    double ep = -1.0, td = -1.0, pr = -1.0;
    EXPECT_TRUE(parse_timer_state_csv(csv, &st, &ep, &td, &pr, &ld));
    EXPECT_EQ_INT(st, 1);
    EXPECT_TRUE(fabs(ep - 1766201234.500) < 0.002);
    EXPECT_TRUE(fabs(td - 1500.0) < 0.002);
    EXPECT_TRUE(fabs(pr - 0.0) < 0.002);
    EXPECT_EQ_INT(ld, 1500);

    // Corrupt / out-of-range rejections
    EXPECT_FALSE(parse_timer_state_csv("", &st, &ep, &td, &pr, &ld));
    EXPECT_FALSE(parse_timer_state_csv("9,100,100,0,100", &st, &ep, &td, &pr, &ld));
    EXPECT_FALSE(parse_timer_state_csv("1,-1,100,0,100", &st, &ep, &td, &pr, &ld));
    EXPECT_FALSE(parse_timer_state_csv("1,100,400000,0,100", &st, &ep, &td, &pr, &ld));
    EXPECT_FALSE(parse_timer_state_csv("1,100,100,0,100,extra", &st, &ep, &td, &pr, &ld));
}

static void test_format_adaptive_time(void) {
    char out[8];
    EXPECT_EQ_INT(format_adaptive_time(0, out), 5);     EXPECT_EQ_STR(out, "00:00");
    EXPECT_EQ_INT(format_adaptive_time(1, out), 5);     EXPECT_EQ_STR(out, "00:01");
    EXPECT_EQ_INT(format_adaptive_time(59, out), 5);    EXPECT_EQ_STR(out, "00:59");
    EXPECT_EQ_INT(format_adaptive_time(60, out), 5);    EXPECT_EQ_STR(out, "01:00");
    EXPECT_EQ_INT(format_adaptive_time(61, out), 2);    EXPECT_EQ_STR(out, "1m");
    EXPECT_EQ_INT(format_adaptive_time(120, out), 2);   EXPECT_EQ_STR(out, "1m");
    EXPECT_EQ_INT(format_adaptive_time(121, out), 2);   EXPECT_EQ_STR(out, "2m");
    EXPECT_EQ_INT(format_adaptive_time(900, out), 3);   EXPECT_EQ_STR(out, "14m");
    EXPECT_EQ_INT(format_adaptive_time(3600, out), 3);  EXPECT_EQ_STR(out, "59m");
    EXPECT_EQ_INT(format_adaptive_time(3601, out), 5);  EXPECT_EQ_STR(out, "1h00m");
    EXPECT_EQ_INT(format_adaptive_time(5400, out), 5);  EXPECT_EQ_STR(out, "1h29m");
    EXPECT_EQ_INT(format_adaptive_time(36001, out), 6); EXPECT_EQ_STR(out, "10h00m");

    EXPECT_TRUE(status_width_for_text("00:00", 5) == 48.0);
    EXPECT_TRUE(status_width_for_text("24m", 3) == 48.0);
    EXPECT_TRUE(status_width_for_text("1h00m", 5) == 56.0);
    EXPECT_TRUE(status_width_for_text("10h00m", 6) == 64.0);
}

static void test_presets(void) {
    char lbl[8];
    format_preset_label(45, lbl);      EXPECT_EQ_STR(lbl, "45s");
    format_preset_label(300, lbl);     EXPECT_EQ_STR(lbl, "5m");
    format_preset_label(90, lbl);      EXPECT_EQ_STR(lbl, "1:30");
    format_preset_label(3600, lbl);    EXPECT_EQ_STR(lbl, "1h");
    format_preset_label(5400, lbl);    EXPECT_EQ_STR(lbl, "1h30m");
    format_preset_label(7200, lbl);    EXPECT_EQ_STR(lbl, "2h");
    format_preset_label(43200, lbl);   EXPECT_EQ_STR(lbl, "12h");
    format_preset_label(45000, lbl);   EXPECT_EQ_STR(lbl, "12h"); // >=10h compact

    int sec[4];
    EXPECT_TRUE(parse_presets_csv("60,600,1800,2700", sec));
    EXPECT_EQ_INT(sec[0], 60);
    EXPECT_EQ_INT(sec[1], 600);
    EXPECT_EQ_INT(sec[2], 1800);
    EXPECT_EQ_INT(sec[3], 2700);

    char csv[64];
    format_presets_csv(sec, csv);
    EXPECT_EQ_STR(csv, "60,600,1800,2700");

    // Corrupt / out-of-range CSV falls back cleanly to defaults
    EXPECT_FALSE(parse_presets_csv("0,600,1800,2700", sec));
    EXPECT_EQ_INT(sec[0], 300);
    EXPECT_EQ_INT(sec[3], 3000);
    EXPECT_FALSE(parse_presets_csv("300,900,1500", sec));
    EXPECT_FALSE(parse_presets_csv("300,900,1500,400000", sec));
    EXPECT_FALSE(parse_presets_csv("300,900,1500,3000,10", sec));
}

static void test_update_semver_and_headers(void) {
    EXPECT_TRUE(is_version_newer("v1.2.0", "v1.1.0"));
    EXPECT_TRUE(is_version_newer("v2.0.0", "v1.9.9"));
    EXPECT_FALSE(is_version_newer("v1.2.0", "v1.2.0"));
    EXPECT_FALSE(is_version_newer("v1.1.0", "v1.2.0"));
    EXPECT_FALSE(is_version_newer("not-a-ver", "v1.2.0"));

    char tag[16] = {0};
    const char *validHdr =
        "HTTP/2 302 \r\n"
        "location: https://github.com/mustafasahin0/BasicTimer/releases/tag/v1.2.0\r\n\r\n";
    EXPECT_TRUE(extract_github_release_tag(validHdr, tag));
    EXPECT_EQ_STR(tag, "v1.2.0");

    // Reject untrusted redirect host or HTTP downgrade
    const char *evilHdr =
        "HTTP/2 302 \r\n"
        "location: https://evil.example.com/mustafasahin0/BasicTimer/releases/tag/v9.9.9\r\n\r\n";
    EXPECT_FALSE(extract_github_release_tag(evilHdr, tag));

    const char *httpHdr =
        "HTTP/1.1 302 Found\r\n"
        "location: http://github.com/mustafasahin0/BasicTimer/releases/tag/v9.9.9\r\n\r\n";
    EXPECT_FALSE(extract_github_release_tag(httpHdr, tag));
}

int main(void) {
    test_parse_time_seconds();
    test_target_time_parsing();
    test_timer_state_csv();
    test_format_adaptive_time();
    test_presets();
    test_update_semver_and_headers();

    if (gFailures > 0) {
        fprintf(stderr, "BasicTimer tests FAILED (%d failures)\n", gFailures);
        return 1;
    }
    printf("All BasicTimer unit tests passed.\n");
    return 0;
}
