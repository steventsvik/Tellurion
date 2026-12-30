import Testing

struct ProbeTests {
    @Test func theProbeFailsOnPurpose() {
        #expect(1 + 1 == 3, "A probe: this unit test fails on purpose.")
    }
}
