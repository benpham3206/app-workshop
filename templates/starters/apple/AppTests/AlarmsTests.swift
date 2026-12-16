#if MODULE_ALARMS
import Testing

@testable import {{TEST_HOST_NAME}}

/// A person's own words reach a locked screen only when they allowed it.
struct AlarmsTests {
    @Test func theLockScreenShowsAnAlarmLabelOnlyWhenAllowed() {
        #expect(AlarmLabel.shown("Mum's pills", allowed: false) == nil)
        #expect(AlarmLabel.shown("   ", allowed: true) == nil)
        #expect(AlarmLabel.shown(" Pasta ", allowed: true) == "Pasta")
    }
}
#endif
