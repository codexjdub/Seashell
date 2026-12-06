import Foundation
import Testing
@testable import SeashellCore

struct PetStreakTests {
    @Test func thirdQuickPetKneads() {
        var streak = PetStreak()
        let first = streak.pet(at: 0), second = streak.pet(at: 1), third = streak.pet(at: 2)
        #expect(!first && !second && third)
    }

    @Test func slowPetsNeverKnead() {
        var streak = PetStreak()
        let kneads = (0..<10).map { streak.pet(at: Double($0) * PetStreak.window) }
        #expect(!kneads.contains(true))
    }

    @Test func streakStartsAgainAfterKneading() {
        var streak = PetStreak()
        _ = streak.pet(at: 0); _ = streak.pet(at: 0.5); _ = streak.pet(at: 1)
        let fourth = streak.pet(at: 1.5), fifth = streak.pet(at: 2), sixth = streak.pet(at: 2.5)
        #expect(!fourth && !fifth && sixth)
    }

    @Test func oldPetsDropOut() {
        var streak = PetStreak()
        _ = streak.pet(at: 0); _ = streak.pet(at: 1)
        let late = streak.pet(at: 1 + PetStreak.window)
        #expect(!late)
    }
}

struct ArrivalBurstTests {
    @Test func aFewIsNotBig() {
        var burst = ArrivalBurst()
        let big = burst.arrived(ArrivalBurst.bigBatch - 1, at: 0)
        #expect(!big)
    }

    @Test func enoughAtOnceIsBig() {
        var burst = ArrivalBurst()
        let big = burst.arrived(ArrivalBurst.bigBatch + 2, at: 0)
        #expect(big)
    }

    @Test func aBatchInPartsIsBigOnce() {
        // Its first file straight away, the rest a moment later, then more of it.
        var burst = ArrivalBurst()
        let first = burst.arrived(1, at: 0)
        let rest = burst.arrived(ArrivalBurst.bigBatch - 1, at: 0.4)
        let more = burst.arrived(3, at: 1)
        #expect(!first && rest && !more)
    }

    @Test func aFewNowAndThenIsNotBig() {
        var burst = ArrivalBurst()
        let early = burst.arrived(ArrivalBurst.bigBatch - 1, at: 0)
        let later = burst.arrived(ArrivalBurst.bigBatch - 1, at: ArrivalBurst.window + 0.5)
        #expect(!early && !later)
    }

    @Test func anotherBatchLaterIsBigToo() {
        var burst = ArrivalBurst()
        let first = burst.arrived(ArrivalBurst.bigBatch, at: 0)
        let second = burst.arrived(ArrivalBurst.bigBatch, at: ArrivalBurst.window + 0.5)
        #expect(first && second)
    }
}

struct CatLookTests {
    private let utc = TimeZone(identifier: "UTC")!

    private func date(_ month: Int, _ day: Int, in year: Int = 2026, hour: Int = 12) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func look(_ month: Int, _ day: Int, in year: Int = 2026, hour: Int = 12, southern: Bool = false) -> CatLook {
        CatLook.on(date(month, day, in: year, hour: hour), in: utc, southern: southern)
    }

    @Test func santaThroughDecember() {
        #expect(look(12, 1).month == .santa)
        #expect(look(12, 31).month == .santa)
    }

    @Test func pumpkinThroughOctoberUntilHalloween() {
        #expect(look(10, 1).month == .pumpkin)
        #expect(look(10, 30).month == .pumpkin)
        #expect(look(10, 31).month == nil)
        #expect(look(10, 31).day == .halloween)
    }

    @Test func nothingForTheMonthTheRestOfTheYear() {
        for month in [1, 2, 3, 4, 5, 6, 7, 8, 9, 11] {
            #expect(look(month, 15).month == nil)
        }
    }

    @Test func specialDays() {
        let days: [(Int, Int, Int, CatLook.Day)] = [
            (2026, 1, 1, .newYear), (2026, 2, 14, .valentine), (2028, 2, 29, .leapDay), (2026, 3, 20, .spring),
            (2026, 4, 1, .aprilFools), (2026, 8, 8, .catDay), (2026, 9, 5, .anniversary), (2026, 10, 31, .halloween),
            (2026, 11, 1, .birthday), (2026, 12, 24, .christmas), (2026, 12, 25, .christmas), (2026, 12, 31, .newYearsEve),
        ]
        for (year, month, day, expected) in days {
            #expect(look(month, day, in: year).day == expected)
        }
    }

    @Test func anOrdinaryDayIsNothingSpecial() {
        #expect(look(6, 15) == CatLook())
        #expect(look(12, 26).day == nil)
    }

    @Test func christmasAndNewYearsEveKeepTheSantaHat() {
        #expect(look(12, 25) == CatLook(month: .santa, day: .christmas, snows: true))
        #expect(look(12, 31) == CatLook(month: .santa, day: .newYearsEve, snows: true))
    }

    @Test func lunarNewYearFromTheChineseCalendar() {
        #expect(look(2, 17, in: 2026).day == .lunarNewYear)
        #expect(look(2, 6, in: 2027).day == .lunarNewYear)
        #expect(look(1, 26, in: 2028).day == .lunarNewYear)
        #expect(look(2, 7, in: 2027).day == nil)
        #expect(look(2, 5, in: 2027).day == nil)
    }

    @Test func lunarNewYearWinsOnValentinesDay() {
        #expect(look(2, 14, in: 2048).day == .lunarNewYear)
    }

    @Test func fridayThe13th() {
        #expect(look(2, 13, in: 2026).day == .friday13)
        #expect(look(11, 13, in: 2026).day == .friday13)
        // A Tuesday.
        #expect(look(1, 13, in: 2026).day == nil)
    }

    @Test func lateAtNightFromMidnightToFive() {
        #expect(look(6, 15, hour: 0).isLateNight)
        #expect(look(6, 15, hour: 4).isLateNight)
        #expect(!look(6, 15, hour: 5).isLateNight)
        #expect(!look(6, 15, hour: 23).isLateNight)
    }

    @Test func nightcapUnlessTheDayGivesAHat() {
        #expect(look(6, 15, hour: 1).wearsNightcap)
        #expect(look(2, 14, hour: 1).wearsNightcap)
        #expect(!look(12, 10, hour: 1).wearsNightcap)
        #expect(!look(11, 1, hour: 1).wearsNightcap)
        #expect(!look(8, 8, hour: 1).wearsNightcap)
        #expect(!look(6, 15, hour: 12).wearsNightcap)
    }

    @Test func birthdayAndLunarNewYearCelebrate() {
        #expect(look(11, 1).celebrates)
        #expect(look(2, 17, in: 2026).celebrates)
        #expect(!look(1, 1).celebrates)
        #expect(!look(6, 15).celebrates)
    }

    @Test func snowsInDecemberAndJanuaryInTheNorth() {
        for month in [12, 1] { #expect(look(month, 10).snows) }
        for month in [2, 3, 6, 7, 11] { #expect(!look(month, 10).snows) }
        #expect(look(12, 1, hour: 0).snows)
        #expect(!look(11, 30, hour: 23).snows)
        #expect(look(1, 31, hour: 23).snows)
        #expect(!look(2, 1, hour: 0).snows)
    }

    @Test func snowsInJuneAndJulyInTheSouth() {
        for month in [6, 7] { #expect(look(month, 10, southern: true).snows) }
        for month in [12, 1, 5, 8] { #expect(!look(month, 10, southern: true).snows) }
    }

    @Test func southByTheMacsRegion() {
        for code in ["AU", "NZ", "AR", "CL", "ZA", "BR", "UY"] { #expect(CatLook.isSouthern(Locale.Region(code))) }
        for code in ["US", "GB", "JP", "CN", "DE", "CA", "IN", "SG"] { #expect(!CatLook.isSouthern(Locale.Region(code))) }
        #expect(!CatLook.isSouthern(nil))
    }

    @Test func lateNightEndsAtFive() {
        #expect(CatLook.lateNightEnds(after: date(6, 15, hour: 2), in: utc) == date(6, 15, hour: 5))
        #expect(CatLook.lateNightEnds(after: date(6, 15, hour: 9), in: utc) == nil)
    }
}

struct CatIdleTests {
    @Test func momentFallsInTheWindowBeforeDozing() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let moment = CatIdle.moment(using: &generator)
            #expect(moment >= CatIdle.earliest && moment <= CatIdle.latest)
        }
        #expect(CatIdle.latest < CatIdle.dozeAfter)
    }
}

struct CatPounceTests {
    @Test func pouncesOnceWithinReach() {
        var pounce = CatPounce()
        let far = pounce.moved(distance: 200, reach: 60)
        let near = pounce.moved(distance: 50, reach: 60)
        let again = pounce.moved(distance: 10, reach: 60)
        #expect(!far && near && !again)
    }

    @Test func nextDragPouncesAgain() {
        var pounce = CatPounce()
        _ = pounce.moved(distance: 10, reach: 60)
        pounce.ended()
        let next = pounce.moved(distance: 10, reach: 60)
        #expect(next)
    }
}
