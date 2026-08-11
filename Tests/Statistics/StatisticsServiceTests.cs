using Moq;
using Phycock.Common;
using Phycock.Entity;
using Phycock.Entity.Enums;
using Phycock.Models;
using Phycock.Repository;
using Phycock.Service;
using Xunit;

namespace Tests.Statistics
{
    public class StatisticsServiceTests
    {
        [Fact]
        public void GetWeeklyHealthStats_Returns7DayData()
        {
            var healthRepository = new Mock<HealthRecordRepository>(null!);
            var sleepRepository = new Mock<SleepRecordRepository>(null!);
            healthRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateTime>(), It.IsAny<DateTime>()))
                .Returns(new List<HealthRecordEntity>
                {
                    new()
                    {
                        UserId = "user-1",
                        RecordDate = new DateTime(2026, 5, 3),
                        Condition = ConditionLevel.Good,
                        Feeling = FeelingLevel.Normal,
                    },
                });
            var scheduleRepository = new Mock<ScheduleEntryRepository>(null!);
            var service = new StatisticsService(healthRepository.Object, sleepRepository.Object, scheduleRepository.Object);

            var result = service.GetWeeklyHealthStats("user-1", new DateTime(2026, 5, 1));

            Assert.Equal(7, result.Labels.Count);
            Assert.Equal(7, result.ConditionData.Count);
            Assert.Equal(4, result.ConditionData[2]);
        }

        [Fact]
        public void GetWeeklyHealthStats_ExcludesOtherUsersData()
        {
            var healthRepository = new Mock<HealthRecordRepository>(null!);
            var sleepRepository = new Mock<SleepRecordRepository>(null!);
            healthRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateTime>(), It.IsAny<DateTime>()))
                .Returns(new List<HealthRecordEntity>());
            var scheduleRepository = new Mock<ScheduleEntryRepository>(null!);
            var service = new StatisticsService(healthRepository.Object, sleepRepository.Object, scheduleRepository.Object);

            var result = service.GetWeeklyHealthStats("user-1", new DateTime(2026, 5, 1));

            Assert.All(result.ConditionData, Assert.Null);
            healthRepository.Verify(x => x.GetByUserAndRange("user-1", It.IsAny<DateTime>(), It.IsAny<DateTime>()), Times.Once);
        }

        [Fact]
        public void GetWeeklyReport_OrdersCustomTimingByRecordTimeAndDisplaysTime()
        {
            var healthRepository = new Mock<HealthRecordRepository>(null!);
            var sleepRepository = new Mock<SleepRecordRepository>(null!);
            var scheduleRepository = new Mock<ScheduleEntryRepository>(null!);
            healthRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateTime>(), It.IsAny<DateTime>()))
                .Returns(new List<HealthRecordEntity>
                {
                    new()
                    {
                        UserId = "user-1",
                        RecordDate = new DateTime(2026, 5, 3),
                        RecordTiming = RecordTiming.Noon,
                        Condition = ConditionLevel.Good,
                        Feeling = FeelingLevel.Normal,
                    },
                    new()
                    {
                        UserId = "user-1",
                        RecordDate = new DateTime(2026, 5, 3),
                        RecordTiming = RecordTiming.Custom,
                        RecordTime = new TimeOnly(7, 15),
                        Condition = ConditionLevel.Bad,
                        Feeling = FeelingLevel.Normal,
                    },
                });
            sleepRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateTime>(), It.IsAny<DateTime>()))
                .Returns(new List<SleepRecordEntity>());
            scheduleRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateOnly>(), It.IsAny<DateOnly>()))
                .Returns(new List<ScheduleEntryEntity>());
            var service = new StatisticsService(healthRepository.Object, sleepRepository.Object, scheduleRepository.Object);

            var result = service.GetWeeklyReport("user-1", new DateTime(2026, 5, 3));

            var day = Assert.Single(result.Days, x => x.Date == new DateTime(2026, 5, 3));
            Assert.Equal(new[] { "07:15", "訓練開始時" }, day.HealthRecords.Select(x => x.TimingLabel));
        }

        [Fact]
        public void GetWeeklyReport_AllDayScheduleUsesSingleTimelineBar()
        {
            var healthRepository = new Mock<HealthRecordRepository>(null!);
            var sleepRepository = new Mock<SleepRecordRepository>(null!);
            var scheduleRepository = new Mock<ScheduleEntryRepository>(null!);
            healthRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateTime>(), It.IsAny<DateTime>()))
                .Returns(new List<HealthRecordEntity>());
            sleepRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateTime>(), It.IsAny<DateTime>()))
                .Returns(new List<SleepRecordEntity>());
            scheduleRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateOnly>(), It.IsAny<DateOnly>()))
                .Returns(new List<ScheduleEntryEntity>
                {
                    new()
                    {
                        UserId = "user-1",
                        Date = new DateOnly(2026, 5, 3),
                        Session = ScheduleSession.AllDay,
                        Status = ScheduleStatus.Planned,
                        ActivityType = ActivityType.Program,
                    },
                });
            var service = new StatisticsService(healthRepository.Object, sleepRepository.Object, scheduleRepository.Object);

            var result = service.GetWeeklyReport("user-1", new DateTime(2026, 5, 3));

            Assert.Equal(new double[] { 9.5, 15.5 }, Assert.Single(result.TimelineChart.ScheduleAm[0]));
            Assert.Empty(result.TimelineChart.SchedulePm[0]);
        }

        [Fact]
        public void GetWeeklyReport_MultipleEntriesInSameCategoryUseSeparateTimelineBars()
        {
            var healthRepository = new Mock<HealthRecordRepository>(null!);
            var sleepRepository = new Mock<SleepRecordRepository>(null!);
            var scheduleRepository = new Mock<ScheduleEntryRepository>(null!);
            healthRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateTime>(), It.IsAny<DateTime>()))
                .Returns(new List<HealthRecordEntity>());
            sleepRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateTime>(), It.IsAny<DateTime>()))
                .Returns(new List<SleepRecordEntity>());
            scheduleRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateOnly>(), It.IsAny<DateOnly>()))
                .Returns(new List<ScheduleEntryEntity>
                {
                    new()
                    {
                        UserId = "user-1",
                        Date = new DateOnly(2026, 6, 9),
                        Session = ScheduleSession.AM,
                        Status = ScheduleStatus.Attended,
                        ActivityType = ActivityType.Program,
                        StartTime = new TimeOnly(9, 30),
                        EndTime = new TimeOnly(10, 30),
                    },
                    new()
                    {
                        UserId = "user-1",
                        Date = new DateOnly(2026, 6, 9),
                        Session = ScheduleSession.AM,
                        Status = ScheduleStatus.Attended,
                        ActivityType = ActivityType.IndividualTraining,
                        StartTime = new TimeOnly(11, 0),
                        EndTime = new TimeOnly(12, 0),
                    },
                });
            var service = new StatisticsService(healthRepository.Object, sleepRepository.Object, scheduleRepository.Object);

            var result = service.GetWeeklyReport("user-1", new DateTime(2026, 6, 7));

            var june9Index = result.Days.FindIndex(x => x.Date == new DateTime(2026, 6, 9));
            Assert.Equal(
                new List<double[]>
                {
                    new[] { 9.5, 10.5 },
                    new[] { 11.0, 12.0 },
                },
                result.TimelineChart.ScheduleAm[june9Index]);
        }

        [Fact]
        public void GetWeeklyReport_AmAndPmAbsencesUseSeparateTimelineBars()
        {
            var healthRepository = new Mock<HealthRecordRepository>(null!);
            var sleepRepository = new Mock<SleepRecordRepository>(null!);
            var scheduleRepository = new Mock<ScheduleEntryRepository>(null!);
            healthRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateTime>(), It.IsAny<DateTime>()))
                .Returns(new List<HealthRecordEntity>());
            sleepRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateTime>(), It.IsAny<DateTime>()))
                .Returns(new List<SleepRecordEntity>());
            scheduleRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateOnly>(), It.IsAny<DateOnly>()))
                .Returns(new List<ScheduleEntryEntity>
                {
                    new()
                    {
                        UserId = "user-1",
                        Date = new DateOnly(2026, 6, 9),
                        Session = ScheduleSession.AM,
                        Status = ScheduleStatus.Absent,
                        ActivityType = ActivityType.Program,
                    },
                    new()
                    {
                        UserId = "user-1",
                        Date = new DateOnly(2026, 6, 9),
                        Session = ScheduleSession.PM,
                        Status = ScheduleStatus.Absent,
                        ActivityType = ActivityType.Program,
                    },
                });
            var service = new StatisticsService(healthRepository.Object, sleepRepository.Object, scheduleRepository.Object);

            var result = service.GetWeeklyReport("user-1", new DateTime(2026, 6, 7));

            var june9Index = result.Days.FindIndex(x => x.Date == new DateTime(2026, 6, 9));
            Assert.Equal(
                new List<double[]>
                {
                    new[] { 9.5, 12.5 },
                    new[] { 13.5, 15.5 },
                },
                result.TimelineChart.ScheduleAbsent[june9Index]);
        }

        // 睡眠は起床日（EndDate の日付）に全時間を計上する。日跨ぎの睡眠を当日分で
        // 按分すると、前夜の朝側と当夜の就寝分が同じ日に乗って1日15h超になるため。

        /// <summary>週の各日の「本睡眠＋他睡眠」を返す。</summary>
        private static List<double> SleepTotalsByDay(WeeklyReportDto report) =>
            report.Days.Select(x => Math.Round(x.NightSleepHours + x.OtherSleepHours, 2)).ToList();

        private static StatisticsService CreateServiceWithSleep(params SleepRecordEntity[] sleepRecords)
        {
            var healthRepository = new Mock<HealthRecordRepository>(null!);
            var sleepRepository = new Mock<SleepRecordRepository>(null!);
            var scheduleRepository = new Mock<ScheduleEntryRepository>(null!);
            healthRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateTime>(), It.IsAny<DateTime>()))
                .Returns(new List<HealthRecordEntity>());
            scheduleRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateOnly>(), It.IsAny<DateOnly>()))
                .Returns(new List<ScheduleEntryEntity>());
            sleepRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateTime>(), It.IsAny<DateTime>()))
                .Returns(sleepRecords.ToList());
            return new StatisticsService(healthRepository.Object, sleepRepository.Object, scheduleRepository.Object);
        }

        private static SleepRecordEntity NightSleep(DateTime bedTime, DateTime wakeTime) => new()
        {
            UserId = "user-1",
            RecordDate = bedTime.Date,
            StartDate = bedTime,
            EndDate = wakeTime,
            SleepType = SleepType.NightSleep,
        };

        [Fact]
        public void GetWeeklyReport_OvernightSleepCountsOnlyOnWakeDay()
        {
            // 6/8 22:00 就寝 → 6/9 07:00 起床（9時間）
            var service = CreateServiceWithSleep(
                NightSleep(new DateTime(2026, 6, 8, 22, 0, 0), new DateTime(2026, 6, 9, 7, 0, 0)));

            var result = service.GetWeeklyReport("user-1", new DateTime(2026, 6, 7));

            var totals = SleepTotalsByDay(result);
            Assert.Equal(0, totals[1]);   // 6/8（就寝日）には計上しない
            Assert.Equal(9, totals[2]);   // 6/9（起床日）に全時間を計上する
        }

        [Fact]
        public void GetWeeklyReport_SameDayNapCountsOnThatDay()
        {
            var service = CreateServiceWithSleep(new SleepRecordEntity
            {
                UserId = "user-1",
                RecordDate = new DateTime(2026, 6, 9),
                StartDate = new DateTime(2026, 6, 9, 13, 0, 0),
                EndDate = new DateTime(2026, 6, 9, 14, 30, 0),
                SleepType = SleepType.DaytimeNap,
            });

            var result = service.GetWeeklyReport("user-1", new DateTime(2026, 6, 7));

            var june9 = result.Days[2];
            Assert.Equal(0, june9.NightSleepHours);
            Assert.Equal(1.5, june9.OtherSleepHours);
        }

        [Fact]
        public void GetWeeklyReport_UnfinishedSleepIsNotCountedOnAnyDay()
        {
            var service = CreateServiceWithSleep(new SleepRecordEntity
            {
                UserId = "user-1",
                RecordDate = new DateTime(2026, 6, 9),
                StartDate = new DateTime(2026, 6, 9, 22, 0, 0),
                EndDate = null,
                SleepType = SleepType.NightSleep,
            });

            var result = service.GetWeeklyReport("user-1", new DateTime(2026, 6, 7));

            Assert.All(SleepTotalsByDay(result), x => Assert.Equal(0, x));
        }

        [Fact]
        public void GetWeeklyReport_SleepEndingAfterWeekEndIsExcluded()
        {
            // 週末の土曜（6/13）に就寝し、翌週の日曜（6/14）朝に起床する睡眠は
            // 起床日が週外なので、この週のどの日にも計上しない。
            var service = CreateServiceWithSleep(
                NightSleep(new DateTime(2026, 6, 13, 23, 0, 0), new DateTime(2026, 6, 14, 7, 0, 0)));

            var result = service.GetWeeklyReport("user-1", new DateTime(2026, 6, 7));

            Assert.All(SleepTotalsByDay(result), x => Assert.Equal(0, x));
        }

        [Fact]
        public void GetWeeklySleepStats_CountsSleepThatStartedBeforeTheWeek()
        {
            // 週初日（日曜）の朝に終わる睡眠は前日就寝。取得窓を広げていないと
            // 日曜だけ 0h になり、他の曜日は正しいまま気付きにくい。
            var service = CreateServiceWithSleep(
                NightSleep(new DateTime(2026, 6, 6, 23, 0, 0), new DateTime(2026, 6, 7, 7, 30, 0)));

            var result = service.GetWeeklySleepStats("user-1", new DateTime(2026, 6, 7));

            Assert.Equal(8.5, result.SleepHoursData[0]);
        }

        [Fact]
        public void GetWeeklySleepStats_MatchesWeeklyReportDailyTotals()
        {
            var records = new[]
            {
                NightSleep(new DateTime(2026, 6, 7, 22, 30, 0), new DateTime(2026, 6, 8, 6, 30, 0)),
                NightSleep(new DateTime(2026, 6, 8, 23, 0, 0), new DateTime(2026, 6, 9, 7, 0, 0)),
            };

            var stats = CreateServiceWithSleep(records).GetWeeklySleepStats("user-1", new DateTime(2026, 6, 7));
            var report = CreateServiceWithSleep(records).GetWeeklyReport("user-1", new DateTime(2026, 6, 7));

            Assert.Equal(SleepTotalsByDay(report), stats.SleepHoursData.Select(x => x ?? 0).ToList());
        }

        [Fact]
        public void GetMonthlyCalendar_PreviousNightSleepIsTheSleepThatEndedThatMorning()
        {
            var healthRepository = new Mock<HealthRecordRepository>(null!);
            var sleepRepository = new Mock<SleepRecordRepository>(null!);
            var scheduleRepository = new Mock<ScheduleEntryRepository>(null!);
            // 6/2 の体調記録。前夜＝6/1 23:00 就寝 → 6/2 06:00 起床（7時間＝適正）
            healthRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateTime>(), It.IsAny<DateTime>()))
                .Returns(new List<HealthRecordEntity>
                {
                    new()
                    {
                        UserId = "user-1",
                        RecordDate = new DateTime(2026, 6, 2),
                        Condition = ConditionLevel.Good,
                        Feeling = FeelingLevel.Normal,
                    },
                });
            scheduleRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateOnly>(), It.IsAny<DateOnly>()))
                .Returns(new List<ScheduleEntryEntity>());
            sleepRepository.Setup(x => x.GetByUserAndRange("user-1", It.IsAny<DateTime>(), It.IsAny<DateTime>()))
                .Returns(new List<SleepRecordEntity>
                {
                    NightSleep(new DateTime(2026, 6, 1, 23, 0, 0), new DateTime(2026, 6, 2, 6, 0, 0)),
                });
            var service = new StatisticsService(healthRepository.Object, sleepRepository.Object, scheduleRepository.Object);

            var calendar = service.GetMonthlyCalendar("user-1", 2026, 6);

            var adequate = calendar.SleepConditionByBand.Bands.Single(x => x.Level == SleepLevel.Adequate);
            Assert.Equal(1, adequate.DayCount);
            Assert.Equal(7, adequate.AverageNightSleepHours);
            Assert.Equal(4, adequate.AverageCondition);
        }
    }
}
