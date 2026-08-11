/* =============================================================================
   Phycock サンプルデータ生成スクリプト（約2年分）

   用途
     公開デモ環境（Azure SQL Database）に、体調・睡眠・通所予定・所感の
     サンプルデータを投入する。実在の個人データは一切含まない。

   実行方法
     sqlcmd -S <server>.database.windows.net -d <db> -U <user> -P <pass> -f 65001 -i sample-data.sql

     -f 65001 は日本語（UTF-8）を文字化けさせないために必要。

     Azure ポータルのクエリエディターへ貼る場合は、先頭の SET 2行と GO を削ってから貼る。
     クエリエディターは既定で QUOTED_IDENTIFIER が ON のため SET は不要で、GO の扱いも
     sqlcmd と異なる。この経路で Azure への投入実績あり（2026-08-11）。

   前提
     対象ユーザー（既定 member1@sample.jp）が ApplicationUser に登録済みであること。
     Identity ユーザーは SQL で作らない。パスワードハッシュを偽造することになるため、
     ユーザー追加はアプリ側の Bootstrap 設定（BootstrapMember 等）で行う。

   冪等性
     4テーブルすべてに自然キーの NOT EXISTS ガードを持つ。再実行しても重複せず、
     既存データの削除・更新も行わない。データを作り直す場合は @Purge を 1 にする。

   注意
     先頭の SET ... GO 以外に GO を入れないこと。本体は 1 バッチで、途中で区切ると
     変数スコープが切れて動作しない。
     Azure SQL の自動休止解除直後は 40613 で失敗することがある。その場合は再実行する。
============================================================================= */

-- HealthRecord / PeriodReflection はフィルター選択されたインデックスを持つため、
-- QUOTED_IDENTIFIER が OFF のセッション（sqlcmd の既定）では INSERT が Msg 1934 で失敗する。
-- パース時に効く設定なので、本体より前の独立したバッチで指定する。
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

SET NOCOUNT ON;

-- ---------------------------------------------------------------------------
-- パラメータ
-- ---------------------------------------------------------------------------

-- 対象ユーザー。Admin にもデータを入れたい場合はメールを差し替えて再実行する。
DECLARE @TargetEmail       nvarchar(256) = N'member1@sample.jp';

-- 生成期間。GETDATE() を都度呼ばず変数へ固定し、日付跨ぎで窓がずれないようにする。
-- Azure SQL の GETDATE() は UTC。App Service に WEBSITE_TIME_ZONE を設定して JST で
-- 運用している場合、JST 午前中は「今日」が入らないので @EndDate を 1 日進める。
DECLARE @EndDate           date = CAST(GETDATE() AS date);
DECLARE @StartDate         date = DATEADD(day, 1, DATEADD(year, -2, @EndDate));

-- カレンダーを「これから」も埋めるため、通所予定だけ未来分を予定ステータスで作る。
DECLARE @FutureScheduleDays int = 14;

-- 1 にすると、生成前に対象ユーザーの既存データを削除して作り直す。
-- デモ環境専用。実データが入った環境では 0 のままにすること。
DECLARE @Purge             bit = 0;

-- ---------------------------------------------------------------------------
-- 対象ユーザーの解決（フェイルファスト）
-- ---------------------------------------------------------------------------

-- Identity は NormalizedEmail に索引を持つため、Email ではなくこちらで引く。
DECLARE @UserId nvarchar(450) =
    (SELECT TOP (1) Id FROM ApplicationUser WHERE NormalizedEmail = UPPER(@TargetEmail));

IF @UserId IS NULL
BEGIN
    RAISERROR (N'対象ユーザーが見つかりません。先にアプリを起動して Bootstrap ユーザーを作成してください。', 16, 1);
    RETURN;
END;

-- 削除は必ず生成より前に置く。スクリプト末尾に置くと、有効化した瞬間に
-- INSERT の直後で走って全件消えるため。
IF @Purge = 1
BEGIN
    DELETE FROM HealthRecord     WHERE UserId = @UserId;
    DELETE FROM SleepRecord      WHERE UserId = @UserId;
    DELETE FROM ScheduleEntry    WHERE UserId = @UserId;
    DELETE FROM PeriodReflection WHERE UserId = @UserId;
END;

DECLARE @LastDate date = DATEADD(day, @FutureScheduleDays, @EndDate);
DECLARE @DayCount int    = DATEDIFF(day, @StartDate, @LastDate) + 1;
DECLARE @SpanDays int    = DATEDIFF(day, @StartDate, @EndDate);

-- ---------------------------------------------------------------------------
-- 日次パラメータテーブル
--   決定論的な擬似乱数を SHA2_256 の先頭 2 バイトから作る。RAND() や NEWID() では
--   再実行のたびに別データになり、冪等性の確認ができないため使わない。
--   2 バイトを int へ変換すると 0〜65535 の非負整数になり、剰余で分岐に使える。
-- ---------------------------------------------------------------------------

DROP TABLE IF EXISTS #Day;
CREATE TABLE #Day
(
    Idx              int      NOT NULL PRIMARY KEY,
    D                date     NOT NULL,
    Dow              tinyint  NOT NULL,   -- 0=日曜。DATEPART は DATEFIRST 依存なので使わない
    Progress         float    NOT NULL,   -- 0.0(期間開始) 〜 1.0(期間終了)。長期的な改善傾向に使う
    IsFuture         bit      NOT NULL,
    R1 int NOT NULL, R2 int NOT NULL, R3 int NOT NULL,
    R4 int NOT NULL, R5 int NOT NULL, R6 int NOT NULL,
    SleepStartMinute int      NULL,
    SleepMinutes     int      NULL,
    BaseCondition    float    NULL,
    BaseFeeling      float    NULL,
    IsDayOff         bit      NULL
);

;WITH Numbers AS
(
    SELECT TOP (@DayCount)
           ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS Idx
    FROM sys.all_objects a CROSS JOIN sys.all_objects b
)
INSERT INTO #Day (Idx, D, Dow, Progress, IsFuture, R1, R2, R3, R4, R5, R6)
SELECT n.Idx,
       c.D,
       -- 1900-01-07 は日曜。既知の日曜を起点にした剰余なら DATEFIRST 設定に影響されない。
       CAST(DATEDIFF(day, '19000107', c.D) % 7 AS tinyint),
       CASE WHEN @SpanDays = 0 THEN 1.0
            ELSE CASE WHEN CAST(n.Idx AS float) / @SpanDays > 1.0 THEN 1.0
                      ELSE CAST(n.Idx AS float) / @SpanDays END
       END,
       CASE WHEN c.D > @EndDate THEN 1 ELSE 0 END,
       r.R1, r.R2, r.R3, r.R4, r.R5, r.R6
FROM Numbers n
CROSS APPLY (SELECT DATEADD(day, n.Idx, @StartDate) AS D) c
CROSS APPLY (SELECT
        CONVERT(int, SUBSTRING(HASHBYTES('SHA2_256', CONCAT(N'phycock-sleep-start-', n.Idx)), 1, 2)) AS R1,
        CONVERT(int, SUBSTRING(HASHBYTES('SHA2_256', CONCAT(N'phycock-sleep-len-',   n.Idx)), 1, 2)) AS R2,
        CONVERT(int, SUBSTRING(HASHBYTES('SHA2_256', CONCAT(N'phycock-condition-',   n.Idx)), 1, 2)) AS R3,
        CONVERT(int, SUBSTRING(HASHBYTES('SHA2_256', CONCAT(N'phycock-feeling-',     n.Idx)), 1, 2)) AS R4,
        CONVERT(int, SUBSTRING(HASHBYTES('SHA2_256', CONCAT(N'phycock-activity-',    n.Idx)), 1, 2)) AS R5,
        CONVERT(int, SUBSTRING(HASHBYTES('SHA2_256', CONCAT(N'phycock-misc-',        n.Idx)), 1, 2)) AS R6
    ) r;

-- 就寝時刻は 21:30〜23:59 に収める。24:00 を跨ぐ開始時刻を作ると RecordDate が
-- 「就寝日」である規約（SleepRecordService.BuildSleepDateTimes）と食い違うため。
UPDATE #Day
SET SleepStartMinute = 1290 + (R1 % 130) + CASE WHEN Dow IN (5, 6) THEN 20 ELSE 0 END,
    SleepMinutes     = 300 + (R2 % 210)
                     + CASE WHEN Dow IN (5, 6) THEN 60 ELSE 0 END  -- 金・土の夜は長め
                     + CAST(30 * Progress AS int);                 -- 2年かけて緩やかに改善

-- 体調・気分の基礎値。前夜の睡眠・季節・長期傾向・週単位の不調期を合成する。
UPDATE d
SET BaseCondition =
        2.70
      + 1.00 * d.Progress
      + CASE WHEN MONTH(d.D) IN (12, 1, 2)      THEN -0.30
             WHEN MONTH(d.D) IN (6, 7)          THEN -0.20
             WHEN MONTH(d.D) IN (4, 5, 10, 11)  THEN  0.20
             ELSE 0 END
      + CASE WHEN p.SleepMinutes IS NULL THEN 0
             ELSE (p.SleepMinutes - 420) / 150.0 * 0.55 END
      -- ノイズ幅を狭めると全日 3 に寄って折れ線が平坦になるため ±0.7 程度は残す。
      + ((d.R3 % 141) - 70) / 100.0
      + CASE WHEN CONVERT(int, SUBSTRING(HASHBYTES('SHA2_256',
                CONCAT(N'phycock-badweek-', d.Idx / 7)), 1, 2)) % 9 = 0
             THEN -0.85 ELSE 0 END
FROM #Day d
LEFT JOIN #Day p ON p.Idx = d.Idx - 1;

UPDATE #Day
SET BaseFeeling = BaseCondition + ((R4 % 80) - 40) / 100.0 + 0.10;

-- 休所日。祝日テーブルは持たず、年末年始・GW を固定で、その他の祝日は
-- 決定論的な剰余（約6%＝年15日前後）で近似する。
UPDATE #Day
SET IsDayOff =
    CASE WHEN Dow IN (0, 6) THEN 1
         WHEN MONTH(D) = 12 AND DAY(D) >= 29 THEN 1
         WHEN MONTH(D) = 1  AND DAY(D) <= 3  THEN 1
         WHEN MONTH(D) = 5  AND DAY(D) BETWEEN 3 AND 5 THEN 1
         WHEN R5 % 17 = 0 THEN 1
         ELSE 0 END;

-- ---------------------------------------------------------------------------
-- 自由記入テキストのプール
--   公開デモ用のため、施設名・支援制度名・個人が特定できる表現は入れない。
-- ---------------------------------------------------------------------------

DROP TABLE IF EXISTS #Text;
CREATE TABLE #Text (Kind varchar(20) NOT NULL, I int NOT NULL, Txt nvarchar(400) NOT NULL,
                    PRIMARY KEY (Kind, I));

INSERT INTO #Text (Kind, I, Txt) VALUES
 ('health', 0, N'朝から頭が重く、動き出すのに時間がかかった。'),
 ('health', 1, N'体は軽め。予定どおりに進められた。'),
 ('health', 2, N'午後になって集中が切れやすかった。'),
 ('health', 3, N'気温差のせいか、だるさが残っている。'),
 ('health', 4, N'休憩をこまめに取ったので最後まで持った。'),
 ('health', 5, N'やることが多く、気持ちに余裕がなかった。'),
 ('health', 6, N'調子は普通。特筆する不調はなし。'),
 ('health', 7, N'寝つきが悪く、日中に眠気が出た。'),

 ('sleep',  0, N'寝つくまでに時間がかかった。'),
 ('sleep',  1, N'途中で一度目が覚めた。'),
 ('sleep',  2, N'よく眠れた。'),
 ('sleep',  3, N'朝までまとめて眠れた。'),
 ('sleep',  4, N'起きたときに疲れが残っていた。'),
 ('sleep',  5, N'短めだが深く眠れた感じがする。'),

 ('nap',    0, N'昼休みに短く横になった。'),
 ('nap',    1, N'眠気が強かったので少し休んだ。'),
 ('nap',    2, N'午後に備えて仮眠。'),
 ('nap',    3, N'目を閉じて休憩した。'),

 ('sched',  0, N'予定どおり参加。'),
 ('sched',  1, N'体調に合わせてペースを落とした。'),
 ('sched',  2, N'前半は集中できた。'),
 ('sched',  3, N'途中で休憩を挟んだ。'),
 ('sched',  4, N'内容は一通り終えられた。'),
 ('sched',  5, N'次回に持ち越した作業がある。'),

 ('evalA',  0, N'全体としては落ち着いて過ごせた。'),
 ('evalA',  1, N'波はあったが、大きく崩れることはなかった。'),
 ('evalA',  2, N'前半は不調だったが、後半に持ち直した。'),
 ('evalA',  3, N'予定していたことはおおむね消化できた。'),
 ('evalA',  4, N'疲れが抜けにくく、無理をしない選択が多かった。'),
 ('evalA',  5, N'集中できる時間を作れた日が増えた。'),

 ('evalB',  0, N'休息と作業のバランスは取れていたと思う。'),
 ('evalB',  1, N'気分の落ち込みは短時間で戻せた。'),
 ('evalB',  2, N'記録を見返すと、朝の調子が全体を左右していた。'),
 ('evalB',  3, N'週の後半に疲労が出やすい傾向は変わらない。'),
 ('evalB',  4, N'早めに切り上げた判断はよかった。'),
 ('evalB',  5, N'できたことを数えるようにしたら気持ちが軽くなった。'),

 ('burden', 0, N'人が多い時間帯は音や視線が気になった。'),
 ('burden', 1, N'予定が続くと後半に集中力が落ちた。'),
 ('burden', 2, N'寝不足の日は昼過ぎの眠気がつらかった。'),
 ('burden', 3, N'気圧の変化がある日に頭痛が出やすかった。'),
 ('burden', 4, N'やることを詰め込みすぎて焦りが出た。'),
 ('burden', 5, N'特に大きな負担は感じなかった。'),

 ('improve',0, N'就寝時刻を30分早めることを続けてみる。'),
 ('improve',1, N'午後に短い休憩を1回増やす。'),
 ('improve',2, N'予定は1日2件までにとどめる。'),
 ('improve',3, N'不調のサインが出たら早めに切り上げる。'),
 ('improve',4, N'記録を朝と夜の2回に絞って続ける。'),
 ('improve',5, N'負荷の高い作業は午前中に寄せる。'),

 ('appet',  0, N'三食とも食べられた。'),
 ('appet',  1, N'朝食が入らない日が何度かあった。'),
 ('appet',  2, N'食欲は安定していた。'),
 ('appet',  3, N'不調の日は量が減ったが、欠食はしなかった。'),
 ('appet',  4, N'間食が増えた自覚がある。'),
 ('appet',  5, N'食べる時間が不規則になりがちだった。'),

 ('slpcmt', 0, N'寝つきは概ね良好だった。'),
 ('slpcmt', 1, N'中途覚醒が数回あった。'),
 ('slpcmt', 2, N'睡眠時間は足りていた。'),
 ('slpcmt', 3, N'休日に寝すぎて生活リズムが乱れた。'),
 ('slpcmt', 4, N'寝る前の画面時間が長かった。'),
 ('slpcmt', 5, N'起床時刻はほぼ一定に保てた。');

DECLARE @NHealth  int = (SELECT COUNT(*) FROM #Text WHERE Kind = 'health');
DECLARE @NSleep   int = (SELECT COUNT(*) FROM #Text WHERE Kind = 'sleep');
DECLARE @NNap     int = (SELECT COUNT(*) FROM #Text WHERE Kind = 'nap');
DECLARE @NSched   int = (SELECT COUNT(*) FROM #Text WHERE Kind = 'sched');
DECLARE @NEvalA   int = (SELECT COUNT(*) FROM #Text WHERE Kind = 'evalA');
DECLARE @NEvalB   int = (SELECT COUNT(*) FROM #Text WHERE Kind = 'evalB');
DECLARE @NBurden  int = (SELECT COUNT(*) FROM #Text WHERE Kind = 'burden');
DECLARE @NImprove int = (SELECT COUNT(*) FROM #Text WHERE Kind = 'improve');
DECLARE @NAppet   int = (SELECT COUNT(*) FROM #Text WHERE Kind = 'appet');
DECLARE @NSlpCmt  int = (SELECT COUNT(*) FROM #Text WHERE Kind = 'slpcmt');

-- ---------------------------------------------------------------------------
-- 1. 体調記録（HealthRecord）
--    平日は 起床時／開始時／終了時／就眠時 の4回、休日は 起床時／就眠時 の2回。
--    まれに任意時刻の記録を混ぜ、Custom タイミングの表示も確認できるようにする。
-- ---------------------------------------------------------------------------

DROP TABLE IF EXISTS #Health;
CREATE TABLE #Health
(
    RecordDate   datetime2 NOT NULL,
    RecordTiming int       NOT NULL,
    RecordTime   time      NULL,
    [Condition]  int       NOT NULL,
    Feeling      int       NOT NULL,
    SymptomFlags bigint    NOT NULL,
    Memo         nvarchar(1000) NULL,
    Stamp        datetime2 NOT NULL
);

INSERT INTO #Health (RecordDate, RecordTiming, RecordTime, [Condition], Feeling, SymptomFlags, Memo, Stamp)
SELECT CAST(d.D AS datetime2),
       t.Timing,
       CASE WHEN t.Timing = 4 THEN CAST(t.ClockTime AS time) ELSE NULL END,
       v.Cond,
       v.Feel,
       -- 症状は体調・気分の低さから決める。ビットが重複しないので単純加算でよい。
       CASE WHEN v.Cond <= 2 THEN 16384 + 32768 ELSE 0 END          -- 疲労・体が重い
     + CASE WHEN v.Feel <= 2 THEN 128 + 256 ELSE 0 END              -- 落ち込み・不安
     + CASE WHEN rr.R % 7  = 0 THEN 1 ELSE 0 END                    -- 頭痛
     + CASE WHEN rr.R % 11 = 0 THEN 8192 ELSE 0 END                 -- 眠気
     + CASE WHEN rr.R % 13 = 0 THEN 2048 ELSE 0 END                 -- 集中力低下
     + CASE WHEN rr.R % 19 = 0 THEN 512 ELSE 0 END,                 -- いらいら
       CASE WHEN rr.R % 5 = 0
            THEN (SELECT Txt FROM #Text WHERE Kind = 'health' AND I = rr.R % @NHealth)
            ELSE NULL END,
       -- datetime2 は加算演算子を持たないため、日付＋時刻の合成は datetime を経由する。
       DATEADD(minute, rr.R % 25, CAST(CAST(d.D AS datetime) + CAST(t.ClockTime AS datetime) AS datetime2))
FROM #Day d
CROSS JOIN (VALUES (0, '07:15'), (1, '09:40'), (2, '15:20'), (3, '22:40'), (4, '15:30')) AS t(Timing, ClockTime)
CROSS APPLY (SELECT CONVERT(int, SUBSTRING(HASHBYTES('SHA2_256',
                CONCAT(N'phycock-hr-', d.Idx, N'-', t.Timing)), 1, 2)) AS R) rr
CROSS APPLY (SELECT
        -- タイミング別の補正。夕方は疲労で下がり、朝は前夜の睡眠を強く反映する。
        -- タイミングごとのゆらぎを足さないと丸め後の値が日内で揃い、日平均が整数に
        -- 張り付いて週次の折れ線が平坦になるため、±0.25 の振れを持たせる。
        d.BaseCondition + CASE t.Timing WHEN 0 THEN 0.25 WHEN 2 THEN -0.60 WHEN 3 THEN -0.25 ELSE 0 END
                        + ((rr.R % 51) - 25) / 100.0 AS C,
        d.BaseFeeling   + CASE t.Timing WHEN 0 THEN 0.15 WHEN 2 THEN -0.45 WHEN 3 THEN -0.15 ELSE 0 END
                        + ((rr.R / 3 % 51) - 25) / 100.0 AS F) b
CROSS APPLY (SELECT
        CASE WHEN b.C < 1 THEN 1 WHEN b.C > 5 THEN 5 ELSE CAST(ROUND(b.C, 0) AS int) END AS Cond,
        CASE WHEN b.F < 1 THEN 1 WHEN b.F > 5 THEN 5 ELSE CAST(ROUND(b.F, 0) AS int) END AS Feel) v
WHERE d.IsFuture = 0
  AND (
        (t.Timing IN (0, 3))                                        -- 起床時・就眠時は毎日
     OR (t.Timing IN (1, 2) AND d.IsDayOff = 0)                     -- 開始時・終了時は通所日のみ
     OR (t.Timing = 4 AND d.R6 % 23 = 0)                            -- 任意時刻はまれに
      );

INSERT INTO HealthRecord
    (UserId, RecordDate, RecordTiming, RecordTime, SymptomFlags, [Condition], Feeling, Memo,
     DelFlag, CreateApplicationUserId, UpdateApplicationUserId, CreateDate, UpdateDate)
SELECT @UserId, h.RecordDate, h.RecordTiming, h.RecordTime, h.SymptomFlags, h.[Condition], h.Feeling, h.Memo,
       0, @UserId, @UserId, h.Stamp, h.Stamp
FROM #Health h
WHERE NOT EXISTS (
    -- 自然キーは (UserId, RecordDate, RecordTiming, RecordTime)。フィルター付き一意
    -- インデックスと同じ DelFlag = 0 の条件で判定しないと、再実行時に index 違反になる。
    SELECT 1 FROM HealthRecord e
    WHERE e.UserId = @UserId
      AND e.RecordDate = h.RecordDate
      AND e.RecordTiming = h.RecordTiming
      AND ((e.RecordTime IS NULL AND h.RecordTime IS NULL) OR e.RecordTime = h.RecordTime)
      AND e.DelFlag = 0
);

-- ---------------------------------------------------------------------------
-- 2. 睡眠記録（SleepRecord）
--    RecordDate は「就寝した日」。StartDate は当日夜、EndDate は翌朝になる。
--    日次合計（RecordDate 基準）とタイムライン（日跨ぎ考慮）が同じ夜を指すよう、
--    SleepRecordService.BuildSleepDateTimes と同じ規約で作る。
-- ---------------------------------------------------------------------------

DROP TABLE IF EXISTS #Sleep;
CREATE TABLE #Sleep
(
    RecordDate datetime2 NOT NULL,
    StartDate  datetime2 NOT NULL,
    EndDate    datetime2 NULL,
    SleepType  int       NOT NULL,
    Memo       nvarchar(500) NULL,
    Stamp      datetime2 NOT NULL
);

-- 本睡眠：毎日1件
INSERT INTO #Sleep (RecordDate, StartDate, EndDate, SleepType, Memo, Stamp)
SELECT CAST(d.D AS datetime2),
       s.StartDate,
       DATEADD(minute, d.SleepMinutes, s.StartDate),
       0,
       CASE WHEN d.R2 % 4 = 0
            THEN (SELECT Txt FROM #Text WHERE Kind = 'sleep' AND I = d.R2 % @NSleep)
            ELSE NULL END,
       DATEADD(minute, 10 + (d.R1 % 30), DATEADD(minute, d.SleepMinutes, s.StartDate))
FROM #Day d
CROSS APPLY (SELECT DATEADD(minute, d.SleepStartMinute, CAST(d.D AS datetime2)) AS StartDate) s
WHERE d.IsFuture = 0;

-- 仮眠：通所日のうち約4分の1。眠気が強かった日という想定で本睡眠が短い日に寄せる。
INSERT INTO #Sleep (RecordDate, StartDate, EndDate, SleepType, Memo, Stamp)
SELECT CAST(d.D AS datetime2),
       s.StartDate,
       DATEADD(minute, 15 + (d.R4 % 45), s.StartDate),
       CASE WHEN d.R5 % 7 = 0 THEN 2 ELSE 1 END,     -- まれに「施設での休息」も混ぜて種別を出し分ける
       CASE WHEN d.R4 % 3 = 0
            THEN (SELECT Txt FROM #Text WHERE Kind = 'nap' AND I = d.R4 % @NNap)
            ELSE NULL END,
       DATEADD(minute, 70, s.StartDate)
FROM #Day d
CROSS APPLY (SELECT DATEADD(minute, 750 + (d.R3 % 120), CAST(d.D AS datetime2)) AS StartDate) s
WHERE d.IsFuture = 0
  AND (d.SleepMinutes < 400 OR d.R6 % 5 = 0);

INSERT INTO SleepRecord
    (UserId, RecordDate, StartDate, EndDate, SleepType, Memo,
     DelFlag, CreateApplicationUserId, UpdateApplicationUserId, CreateDate, UpdateDate)
SELECT @UserId, s.RecordDate, s.StartDate, s.EndDate, s.SleepType, s.Memo,
       0, @UserId, @UserId, s.Stamp, s.Stamp
FROM #Sleep s
WHERE NOT EXISTS (
    -- SleepRecord には一意インデックスが無く、ガードを外すと再実行で静かに二重計上される。
    SELECT 1 FROM SleepRecord e
    WHERE e.UserId = @UserId
      AND e.RecordDate = s.RecordDate
      AND e.SleepType = s.SleepType
      AND e.StartDate = s.StartDate
      AND e.DelFlag = 0
);

-- ---------------------------------------------------------------------------
-- 3. 通所予定（ScheduleEntry）
--    通所日は午前・午後の2枠。1日・1時間帯につき1件までにして、
--    自然キー (UserId, Date, Session) が重複しないようにする。
-- ---------------------------------------------------------------------------

DROP TABLE IF EXISTS #Sched;
CREATE TABLE #Sched
(
    D            date NOT NULL,
    [Session]    int  NOT NULL,
    IsAtHome     bit  NOT NULL,
    [Status]     int  NOT NULL,
    ActivityType int  NOT NULL,
    ProgramType  int  NULL,
    ActivityNote nvarchar(200) NULL,
    StartTime    time NOT NULL,
    EndTime      time NOT NULL,
    Notes        nvarchar(1000) NULL,
    Stamp        datetime2 NOT NULL,
    PRIMARY KEY (D, [Session])
);

-- 平日（休所日を除く）の午前・午後
INSERT INTO #Sched (D, [Session], IsAtHome, [Status], ActivityType, ProgramType, ActivityNote, StartTime, EndTime, Notes, Stamp)
SELECT d.D,
       t.Session,
       CASE WHEN d.R6 % 5 = 0 THEN 1 ELSE 0 END,
       CASE WHEN d.IsFuture = 1 THEN 0                              -- 未来は「予定」
            WHEN d.R2 % 29 = 0 THEN 2                               -- 欠席
            WHEN t.Session = 0 AND d.R2 % 23 = 0 THEN 3             -- 遅刻
            WHEN t.Session = 1 AND d.R2 % 31 = 0 THEN 4             -- 早退
            ELSE 1 END,                                             -- 通所済み
       a.ActivityType,
       CASE WHEN a.ActivityType = 0 THEN rr.R % 6 ELSE NULL END,
       CASE WHEN a.ActivityType = 1 THEN N'個別の作業時間' ELSE NULL END,
       CAST(t.StartTime AS time),
       CAST(t.EndTime AS time),
       -- 振り返りメモは実績があってこそなので、未来の「予定」には付けない。
       CASE WHEN rr.R % 6 = 0 AND d.IsFuture = 0
            THEN (SELECT Txt FROM #Text WHERE Kind = 'sched' AND I = rr.R % @NSched)
            ELSE NULL END,
       DATEADD(minute, rr.R % 40, CAST(CAST(d.D AS datetime) + CAST('08:40' AS datetime) AS datetime2))
FROM #Day d
CROSS JOIN (VALUES (0, '09:30', '12:00'), (1, '13:00', '15:30')) AS t([Session], StartTime, EndTime)
CROSS APPLY (SELECT CONVERT(int, SUBSTRING(HASHBYTES('SHA2_256',
                CONCAT(N'phycock-sc-', d.Idx, N'-', t.[Session])), 1, 2)) AS R) rr
CROSS APPLY (SELECT
        CASE
             -- 期間中盤に2週間の実習ブロックを置き、活動種別の色分けが分かるようにする。
             WHEN d.Idx BETWEEN 430 AND 441 THEN 7                  -- 実習
             WHEN t.[Session] = 0 THEN CASE WHEN rr.R % 5 = 0 THEN 1 ELSE 0 END
             ELSE CASE
                    WHEN rr.R % 10 IN (5, 6) THEN 1                 -- 個別
                    WHEN rr.R % 10 = 7 THEN 2                       -- 部署活動
                    WHEN rr.R % 10 = 8 THEN 5                       -- 面談
                    WHEN rr.R % 10 = 9 THEN 3                       -- 外出
                    ELSE 0 END                                      -- プログラム
        END AS ActivityType) a
WHERE d.IsDayOff = 0;

-- 休日の私的予定。カレンダーが平日だけにならないよう、土日にも少し置く。
INSERT INTO #Sched (D, [Session], IsAtHome, [Status], ActivityType, ProgramType, ActivityNote, StartTime, EndTime, Notes, Stamp)
SELECT d.D, 2, 0,
       CASE WHEN d.IsFuture = 1 THEN 0 ELSE 1 END,
       6, NULL, N'私的な予定',
       CAST('10:00' AS time), CAST('12:00' AS time), NULL,
       CAST(CAST(d.D AS datetime) + CAST('09:00' AS datetime) AS datetime2)
FROM #Day d
WHERE d.Dow IN (0, 6)
  AND d.R1 % 3 = 0;

INSERT INTO ScheduleEntry
    ([UserId], [Date], [Session], IsAtHome, [Status], ActivityType, ProgramType, ActivityNote,
     StartTime, EndTime, Notes,
     DelFlag, CreateApplicationUserId, UpdateApplicationUserId, CreateDate, UpdateDate)
SELECT @UserId, s.D, s.[Session], s.IsAtHome, s.[Status], s.ActivityType, s.ProgramType, s.ActivityNote,
       s.StartTime, s.EndTime, s.Notes,
       0, @UserId, @UserId, s.Stamp, s.Stamp
FROM #Sched s
WHERE NOT EXISTS (
    -- ScheduleEntry にも一意インデックスが無いため、再実行時の重複はここでしか防げない。
    SELECT 1 FROM ScheduleEntry e
    WHERE e.UserId = @UserId
      AND e.[Date] = s.D
      AND e.[Session] = s.[Session]
      AND e.DelFlag = 0
);

-- ---------------------------------------------------------------------------
-- 4. 期間所感（PeriodReflection）
--    週次の PeriodStart は日曜、月次は月初 00:00。ここを外すと行は入るのに
--    画面に所感が出ない（DB を見ても正常に見える）ため、日曜アンカーで算出する。
-- ---------------------------------------------------------------------------

DROP TABLE IF EXISTS #Period;
CREATE TABLE #Period
(
    PeriodType  int       NOT NULL,
    PeriodStart datetime2 NOT NULL,
    R           int       NOT NULL,
    Stamp       datetime2 NOT NULL,
    PRIMARY KEY (PeriodType, PeriodStart)
);

INSERT INTO #Period (PeriodType, PeriodStart, R, Stamp)
SELECT 0, w.WeekStart,
       CONVERT(int, SUBSTRING(HASHBYTES('SHA2_256', CONCAT(N'phycock-wk-', w.WeekStart)), 1, 2)),
       DATEADD(hour, 20, DATEADD(day, 6, w.WeekStart))
FROM (
    SELECT DISTINCT CAST(DATEADD(day, -(DATEDIFF(day, '19000107', d.D) % 7), d.D) AS datetime2) AS WeekStart
    FROM #Day d
    WHERE d.IsFuture = 0
) w
WHERE w.WeekStart >= CAST(@StartDate AS datetime2)
  AND w.WeekStart <= CAST(@EndDate AS datetime2);

INSERT INTO #Period (PeriodType, PeriodStart, R, Stamp)
SELECT 1, m.MonthStart,
       CONVERT(int, SUBSTRING(HASHBYTES('SHA2_256', CONCAT(N'phycock-mo-', m.MonthStart)), 1, 2)),
       -- EOMONTH は date を返すため、時刻を足す前に datetime2 へ寄せる。
       DATEADD(hour, 20, CAST(EOMONTH(m.MonthStart) AS datetime2))
FROM (
    SELECT DISTINCT CAST(DATEFROMPARTS(YEAR(d.D), MONTH(d.D), 1) AS datetime2) AS MonthStart
    FROM #Day d
    WHERE d.IsFuture = 0
) m
WHERE m.MonthStart >= CAST(@StartDate AS datetime2);

INSERT INTO PeriodReflection
    (UserId, PeriodType, PeriodStart, SelfEvaluation, Burden, Improvement, Appetite, [Sleep],
     DelFlag, CreateApplicationUserId, UpdateApplicationUserId, CreateDate, UpdateDate)
SELECT @UserId, p.PeriodType, p.PeriodStart,
       -- 自己評価は2つのプールを連結し、105週分でも同じ文面が並ばないようにする。
       (SELECT Txt FROM #Text WHERE Kind = 'evalA'   AND I = p.R % @NEvalA)
       + N' '
       + (SELECT Txt FROM #Text WHERE Kind = 'evalB' AND I = (p.R / 7) % @NEvalB),
       (SELECT Txt FROM #Text WHERE Kind = 'burden'  AND I = (p.R / 3)  % @NBurden),
       (SELECT Txt FROM #Text WHERE Kind = 'improve' AND I = (p.R / 11) % @NImprove),
       (SELECT Txt FROM #Text WHERE Kind = 'appet'   AND I = (p.R / 13) % @NAppet),
       (SELECT Txt FROM #Text WHERE Kind = 'slpcmt'  AND I = (p.R / 17) % @NSlpCmt),
       0, @UserId, @UserId, p.Stamp, p.Stamp
FROM #Period p
WHERE NOT EXISTS (
    SELECT 1 FROM PeriodReflection e
    WHERE e.UserId = @UserId
      AND e.PeriodType = p.PeriodType
      AND e.PeriodStart = p.PeriodStart
      AND e.DelFlag = 0
);

-- ---------------------------------------------------------------------------
-- 結果レポート
-- ---------------------------------------------------------------------------

SELECT N'対象ユーザー' AS 項目, @TargetEmail AS 値
UNION ALL SELECT N'期間',        CONCAT(CONVERT(varchar(10), @StartDate, 23), N' 〜 ', CONVERT(varchar(10), @EndDate, 23))
UNION ALL SELECT N'体調記録',     CAST((SELECT COUNT(*) FROM HealthRecord     WHERE UserId = @UserId AND DelFlag = 0) AS varchar(20))
UNION ALL SELECT N'睡眠記録',     CAST((SELECT COUNT(*) FROM SleepRecord      WHERE UserId = @UserId AND DelFlag = 0) AS varchar(20))
UNION ALL SELECT N'通所予定',     CAST((SELECT COUNT(*) FROM ScheduleEntry    WHERE UserId = @UserId AND DelFlag = 0) AS varchar(20))
UNION ALL SELECT N'期間所感',     CAST((SELECT COUNT(*) FROM PeriodReflection WHERE UserId = @UserId AND DelFlag = 0) AS varchar(20));

DROP TABLE IF EXISTS #Day;
DROP TABLE IF EXISTS #Text;
DROP TABLE IF EXISTS #Health;
DROP TABLE IF EXISTS #Sleep;
DROP TABLE IF EXISTS #Sched;
DROP TABLE IF EXISTS #Period;

