import Testing
@testable import dictate

/// Each pair is (as the model writes it, as typed).
struct UnitsTests {
    @Test(arguments: [
        ("It uses 5 megabytes and takes 200 milliseconds.", "It uses 5 MB and takes 200 ms."),
        ("The file is 2 kilobytes and the link is 100 megabits per second.", "The file is 2 KB and the link is 100 Mbps."),
        ("Latency is 200 milliseconds and 50 microseconds and 10 nanoseconds.", "Latency is 200 ms and 50 µs and 10 ns."),
        ("It is 4MB or 4 megabytes and 512KB.", "It is 4 MB or 4 MB and 512 KB."),
        ("The CPU runs at 3 GHz and has 16 GB.", "The CPU runs at 3 GHz and has 16 GB."),
        ("at 2.4 gigahertz", "at 2.4 GHz"),
        ("1 megabyte per second", "1 MB/s"),
        ("a 5-megabyte file", "a 5 MB file"),
        ("1,500 milliseconds", "1,500 ms"),
        ("5KB/s", "5 KB/s"),
        ("Latency is five milliseconds.", "Latency is 5 ms."),
        ("It takes a hundred milliseconds.", "It takes 100 ms."),
        ("Two hundred and fifty megabytes per second.", "250 MB/s."),
        ("a twenty-five megabyte file", "a 25 MB file"),
        ("two thousand five hundred milliseconds", "2500 ms"),
        ("fifteen hundred megabytes", "1500 MB"),
    ])
    func converts(_ said: String, _ typed: String) {
        #expect(Units.apply(said) == typed)
    }

    @Test(arguments: [
        ("Sales grew five percent this year.", "Sales grew 5% this year."),
        ("It dropped twenty five percent.", "It dropped 25%."),
        ("It dropped twenty-five percent.", "It dropped 25%."),
        ("One hundred and fifty percent.", "150%."),
        ("I am a hundred percent sure.", "I am 100% sure."),
        ("About 12 percent of users and 3.5 percent of revenue.", "About 12% of users and 3.5% of revenue."),
        ("A rate of two point five percent.", "A rate of 2.5%."),
        ("Zero percent interest, 40 per cent off.", "0% interest, 40% off."),
        ("Up 7percent.", "Up 7%."),
        ("Between five and ten percent.", "Between 5 and 10%."),
        ("From twenty to thirty percent.", "From 20 to 30%."),
        ("One or two percent.", "1 or 2%."),
        ("Two hundred and five percent.", "205%."),
        ("Ten and five percent of the rest.", "10 and 5% of the rest."),
    ])
    func percents(_ said: String, _ typed: String) {
        #expect(Units.apply(said) == typed)
    }

    @Test(arguments: [
        "Wait 5 minutes then 30 seconds.",
        "I waited 3 hours and 10 seconds.",
        "a few megabytes of memory",
        "I bought two five megabyte files.",
        "two five six megabytes",
        "I called two Hertz offices about the rental.",
        "hundred hundred hundred hundred hundred hundred hundred hundred hundred hundred milliseconds.",
        "Nine nine percent.",
        "It is 8 bytes and 64 bits.",
        "A 10 gigabit network.",
        "That is 3x faster.",
        "the MBA program",
        "version 5GBX",
        "a few percent of users",
        "What percent of the vote?",
        "The percentage is high.",
        "Someone percent.",
    ])
    func leavesProse(_ said: String) {
        #expect(Units.apply(said) == said)
    }
}
