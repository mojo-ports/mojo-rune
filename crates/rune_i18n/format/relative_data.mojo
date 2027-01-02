# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/format/relative_data.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact CLDR `relativeTime` tables.

All 36 locale entries store byte spans into `REL_POOL`.

Port notes: the Rust `&'static` references become locale ids (`REL_*`, index into `relative_locales()`);
`lookup` returns the id, so pointer equality in the upstream tests becomes id equality. `RelativeUnit`
is a set of integer constants (`UNIT_*`) defined here, because `format/datetime.mojo` imports this module
and Mojo has no import cycles. `PluralCategory` is the integer constants of `format/mod.mojo`.
"""

from rune_i18n.format.mod import PLURAL_FEW, PLURAL_MANY, PLURAL_ONE
from rune_i18n.format.names_data import normalize_parts

comptime UNIT_SECOND = 0
comptime UNIT_MINUTE = 1
comptime UNIT_HOUR = 2
comptime UNIT_DAY = 3
comptime UNIT_WEEK = 4
comptime UNIT_MONTH = 5
comptime UNIT_QUARTER = 6
comptime UNIT_YEAR = 7

comptime REL_POOL = "in {0} {u}{0} {u} agonow|yesterday|today|tomorrow|last week|this week|next weeklast month|this month|next monthlast quarter|this quarter|next quarterlast year|this year|next yearsecond|secondsminute|minuteshour|hoursday|daysweek|weeksmonth|monthsquarter|quartersyear|yearsvor {0} {u}jetztvorgestern|gestern|heute|morgen|übermorgenletzte Woche|diese Woche|nächste Wocheletzten Monat|diesen Monat|nächsten Monatletztes Quartal|dieses Quartal|nächstes Quartalletztes Jahr|dieses Jahr|nächstes JahrSekunde|SekundenMinute|MinutenStunde|StundenTag|TagenWoche|WochenMonat|MonatenQuartal|QuartalenJahr|Jahrendans {0} {u}il y a {0} {u}maintenantavant-hier|hier|aujourd’hui|demain|après-demainla semaine dernière|cette semaine|la semaine prochainele mois dernier|ce mois-ci|le mois prochainle trimestre dernier|ce trimestre|le trimestre prochainl’année dernière|cette année|l’année prochaineseconde|secondesheure|heuresjour|jourssemaine|semainesmois|moistrimestre|trimestresan|ansdentro de {0} {u}hace {0} {u}ahoraanteayer|ayer|hoy|mañana|pasado mañanala semana pasada|esta semana|la próxima semanael mes pasado|este mes|el próximo mesel trimestre pasado|este trimestre|el próximo trimestreel año pasado|este año|el próximo añosegundo|segundosminuto|minutoshora|horasdía|díassemana|semanasmes|mesesaño|añostra {0} {u}{0} {u} faoral’altro ieri|ieri|oggi|domani|dopodomanisettimana scorsa|questa settimana|settimana prossimamese scorso|questo mese|mese prossimotrimestre scorso|questo trimestre|trimestre prossimoanno scorso|quest’anno|anno prossimosecondo|secondiminuto|minutiora|oregiorno|giornisettimana|settimanemese|mesitrimestre|trimestrianno|anniem {0} {u}há {0} {u}agoraanteontem|ontem|hoje|amanhã|depois de amanhãsemana passada|esta semana|próxima semanamês passado|este mês|próximo mêsúltimo trimestre|este trimestre|próximo trimestreano passado|este ano|próximo anodia|diasmês|mesesano|anosover {0} {u}{0} {u} geledennueergisteren|gisteren|vandaag|morgen|overmorgenvorige week|deze week|volgende weekvorige maand|deze maand|volgende maandvorig kwartaal|dit kwartaal|volgend kwartaalvorig jaar|dit jaar|volgend jaarseconde|secondenminuut|minutenuur|uurdag|dagenweek|wekenmaand|maandenkwartaal|kwartalenjaar|jaarza {0} {u}{0} {u} temuterazprzedwczoraj|wczoraj|dzisiaj|jutro|pojutrzew zeszłym tygodniu|w tym tygodniu|w przyszłym tygodniuw zeszłym miesiącu|w tym miesiącu|w przyszłym miesiącuw zeszłym kwartale|w tym kwartale|w przyszłym kwartalew zeszłym roku|w tym roku|w przyszłym rokusekundę|sekundy|sekund|sekundyminutę|minuty|minut|minutygodzinę|godziny|godzin|godzinydzień|dni|dni|dniatydzień|tygodnie|tygodni|tygodniamiesiąc|miesiące|miesięcy|miesiącakwartał|kwartały|kwartałów|kwartałurok|lata|lat|rokuчерез {0} {u}{0} {u} назадсейчаспозавчера|вчера|сегодня|завтра|послезавтрана прошлой неделе|на этой неделе|на следующей неделев прошлом месяце|в этом месяце|в следующем месяцев прошлом квартале|в этом квартале|в следующем кварталев прошлом году|в этом году|в следующем годусекунду|секунды|секунд|секундыминуту|минуты|минут|минутычас|часа|часов|часадень|дня|дней|днянеделю|недели|недель|неделимесяц|месяца|месяцев|месяцаквартал|квартала|кварталов|кварталагод|года|лет|года{0} {u} томузаразпозавчора|учора|сьогодні|завтра|післязавтраминулого тижня|цього тижня|наступного тижняминулого місяця|цього місяця|наступного місяцяминулого кварталу|цього кварталу|наступного кварталуторік|цього року|наступного рокусекунду|секунди|секунд|секундихвилину|хвилини|хвилин|хвилинигодину|години|годин|годинидень|дні|днів|днятиждень|тижні|тижнів|тижнямісяць|місяці|місяців|місяцяквартал|квартали|кварталів|кварталурік|роки|років|рокуpřed {0} {u}nynípředevčírem|včera|dnes|zítra|pozítříminulý týden|tento týden|příští týdenminulý měsíc|tento měsíc|příští měsícminulé čtvrtletí|toto čtvrtletí|příští čtvrtletíminulý rok|tento rok|příští roksekundu|sekundy|sekund|sekundyminutu|minuty|minut|minutyhodinu|hodiny|hodin|hodinyden|dny|dní|dnetýden|týdny|týdnů|týdneměsíc|měsíce|měsíců|měsícečtvrtletírok|roky|let|rokuo {0} {u}pred {0} {u}predvčerom|včera|dnes|zajtra|pozajtraminulý týždeň|tento týždeň|budúci týždeňminulý mesiac|tento mesiac|budúci mesiacminulý štvrťrok|tento štvrťrok|budúci štvrťrokminulý rok|tento rok|budúci roksekundu|sekundy|sekúnd|sekundyminútu|minúty|minút|minútyhodinu|hodiny|hodín|hodinydeň|dni|dní|dňatýždeň|týždne|týždňov|týždňamesiac|mesiace|mesiacov|mesiacaštvrťrok|štvrťroky|štvrťrokov|štvrťrokarok|roky|rokov|rokaprije {0} {u}sadprekjučer|jučer|danas|sutra|prekosutraprošli tjedan|ovaj tjedan|sljedeći tjedanprošli mjesec|ovaj mjesec|sljedeći mjesecprošli kvartal|ovaj kvartal|sljedeći kvartalprošle godine|ove godine|sljedeće godinesekundu|sekunde|sekundi|sekundeminutu|minute|minuta|minutesat|sata|sati|satadan|dana|dana|danatjedan|tjedna|tjedana|tjednamjesec|mjeseca|mjeseci|mjesecakvartal|kvartala|kvartala|kvartalagodinu|godine|godina|godineза {0} {u}пре {0} {u}садапрекјуче|јуче|данас|сутра|прекосутрапрошле недеље|ове недеље|следеће недељепрошлог месеца|овог месеца|следећег месецапрошлог квартала|овог квартала|следећег кварталапрошле године|ове године|следеће годинесекунду|секунде|секунди|секундеминут|минута|минута|минутасат|сата|сати|сатадан|дана|дана|дананедељу|недеље|недеља|недељемесец|месеца|месеци|месецаквартал|квартала|квартала|кварталагодину|године|година|годинеpeste {0} {u}acum {0} {u}acumalaltăieri|ieri|azi|mâine|poimâinesăptămâna trecută|săptămâna aceasta|săptămâna viitoareluna trecută|luna aceasta|luna viitoaretrimestrul trecut|trimestrul acesta|trimestrul viitoranul trecut|anul acesta|anul viitorsecundă|secundeminut|minuteoră|orezi|zilesăptămână|săptămânilună|lunitrimestru|trimestrean|ani{0} {u} múlva{0} {u} ezelőttmosttegnapelőtt|tegnap|ma|holnap|holnaputánelőző hét|ez a hét|következő hételőző hónap|ez a hónap|következő hónapelőző negyedév|ez a negyedév|következő negyedévelőző év|ez az év|következő évmásodpercpercóranaphéthónapnegyedévév{0} {u} päästä{0} {u} sittennyttoissa päivänä|eilen|tänään|huomenna|ylihuomennaviime viikolla|tällä viikolla|ensi viikollaviime kuussa|tässä kuussa|ensi kuussaviime neljännesvuonna|tänä neljännesvuonna|ensi neljännesvuonnaviime vuonna|tänä vuonna|ensi vuonnasekunnin|sekunninminuutin|minuutintunnin|tunninpäivän|päivänviikon|viikonkuukauden|kuukaudenneljännesvuoden|neljännesvuodenvuoden|vuodenom {0} {u}för {0} {u} sedani förrgår|i går|i dag|i morgon|i övermorgonförra veckan|denna vecka|nästa veckaförra månaden|denna månad|nästa månadförra kvartalet|detta kvartal|nästa kvartali fjol|i år|nästa årsekund|sekunderminut|minutertimme|timmardag|dagarvecka|veckormånad|månaderkvartal|kvartalår|årfor {0} {u} sidennåi forgårs|i går|i dag|i morgen|i overmorgenforrige uke|denne uken|neste ukeforrige måned|denne måneden|neste månedforrige kvartal|dette kvartalet|neste kvartali fjor|i år|neste årminutt|minuttertime|timerdag|dageruke|ukermåned|månederkvartal|kvartalersidste uge|denne uge|næste ugesidste måned|denne måned|næste månedsidste kvartal|dette kvartal|næste kvartalsidste år|i år|næste årminut|minutterdag|dageuge|ugerσε {0} {u}πριν από {0} {u}τώραπροχθές|χθες|σήμερα|αύριο|μεθαύριοπροηγούμενη εβδομάδα|αυτήν την εβδομάδα|επόμενη εβδομάδαπροηγούμενος μήνας|αυτός ο μήνας|επόμενος μήναςπροηγούμενο τρίμηνο|τρέχον τρίμηνο|επόμενο τρίμηνοπέρυσι|φέτος|του χρόνουδευτερόλεπτο|δευτερόλεπταλεπτό|λεπτάώρα|ώρεςημέρα|ημέρεςεβδομάδα|εβδομάδεςμήνα|μήνεςτρίμηνο|τρίμηναέτος|έτη{0} {u} sonra{0} {u} önceşimdievvelsi gün|dün|bugün|yarın|öbür güngeçen hafta|bu hafta|gelecek haftageçen ay|bu ay|gelecek aygeçen çeyrek|bu çeyrek|gelecek çeyrekgeçen yıl|bu yıl|gelecek yılsaniyedakikasaatgünhaftaayçeyrekyılخلال {0} {u}قبل {0} {u}الآنأول أمس|أمس|اليوم|غدًا|بعد الغدالأسبوع الماضي|هذا الأسبوع|الأسبوع القادمالشهر الماضي|هذا الشهر|الشهر القادمالربع الأخير|هذا الربع|الربع القادمالسنة الماضية|هذه السنة|السنة القادمةثانية|ثوانٍدقيقة|دقائقساعة|ساعاتيوم|أيامأسبوع|أسابيعشهر|أشهرربع سنة|أرباع سنةسنة|سنواتבעוד {0} {u}לפני {0} {u}עכשיושלשום|אתמול|היום|מחר|מחרתייםהשבוע שעבר|השבוע|השבוע הבאהחודש שעבר|החודש|החודש הבאהרבעון הקודם|רבעון זה|הרבעון הבאהשנה שעברה|השנה|השנה הבאהשנייה|שניותדקה|דקותשעה|שעותיום|ימיםשבוע|שבועותחודש|חודשיםרבעון|רבעוניםשנה|שנים{0} {u} में{0} {u} पहलेअबबीता परसों|कल|आज|कल|परसोंपिछला सप्ताह|यह सप्ताह|अगला सप्ताहपिछला माह|यह माह|अगला माहपिछली तिमाही|यह तिमाही|अगली तिमाहीपिछला वर्ष|यह वर्ष|अगला वर्षसेकंडमिनटघंटेदिनसप्ताहमहीनेतिमाहीवर्षในอีก {0} {u}{0} {u}ที่ผ่านมาขณะนี้เมื่อวานซืน|เมื่อวาน|วันนี้|พรุ่งนี้|มะรืนนี้สัปดาห์ที่แล้ว|สัปดาห์นี้|สัปดาห์หน้าเดือนที่แล้ว|เดือนนี้|เดือนหน้าไตรมาสที่แล้ว|ไตรมาสนี้|ไตรมาสหน้าปีที่แล้ว|ปีนี้|ปีหน้าวินาทีนาทีชั่วโมงวันสัปดาห์เดือนไตรมาสปีsau {0} {u} nữa{0} {u} trướcbây giờHôm kia|Hôm qua|Hôm nay|Ngày mai|Ngày kiatuần trước|tuần này|tuần sautháng trước|tháng này|tháng sauquý trước|quý này|quý saunăm ngoái|năm nay|năm saugiâyphútgiờngàytuầnthángquýnămdalam {0} {u}{0} {u} yang lalusekarangkemarin lusa|kemarin|hari ini|besok|lusaminggu lalu|minggu ini|minggu depanbulan lalu|bulan ini|bulan berikutnyakuartal lalu|kuartal ini|kuartal berikutnyatahun lalu|tahun ini|tahun depandetikmenitjamhariminggubulankuartaltahun{0} {u} lalukelmarin|semalam|hari ini|esok|lusabulan lalu|bulan ini|bulan depansuku tahun lalu|suku tahun ini|suku tahun depanminitsuku tahun{0} {u}後{0} {u}前今一昨日|昨日|今日|明日|明後日先週|今週|来週先月|今月|来月前四半期|今四半期|翌四半期昨年|今年|来年秒分時間日週間か月四半期年{0}{u} 후{0}{u} 전지금그저께|어제|오늘|내일|모레지난주|이번 주|다음 주지난달|이번 달|다음 달지난 분기|이번 분기|다음 분기작년|올해|내년초분시간일주개월분기년{0}{u}后{0}{u}前现在前天|昨天|今天|明天|后天上周|本周|下周上个月|本月|下个月上季度|本季度|下季度去年|今年|明年秒钟分钟小时天周个月个季度現在前天|昨天|今天|明天|後天上週|本週|下週上個月|這個月|下個月上一季|這一季|下一季分鐘小時週個月季d’aquí a {0} {u}fa {0} {u}araabans-d’ahir|ahir|avui|demà|demà passatla setmana passada|aquesta setmana|la setmana que veel mes passat|aquest mes|el mes que veel trimestre passat|aquest trimestre|el trimestre que vel’any passat|enguany|l’any que vesegon|segonsminut|minutshora|horesdia|diessetmana|setmanesmes|mesosany|anysслед {0} {u}преди {0} {u}сегазавчера|вчера|днес|утре|вдругиденминалата седмица|тази седмица|следващата седмицаминалия месец|този месец|следващия месецминалото тримесечие|това тримесечие|следващото тримесечиеминалата година|тази година|следващата годинасекунда|секундиминута|минутичас|часаден|дниседмица|седмицимесец|месецатримесечие|тримесечиягодина|годиниpo {0} {u}prieš {0} {u}dabaružvakar|vakar|šiandien|rytoj|porytpraėjusią savaitę|šią savaitę|kitą savaitępraėjusį mėnesį|šį mėnesį|kitą mėnesįpraėjusį ketvirtį|šį ketvirtį|kitą ketvirtįpraėjusiais metais|šiais metais|kitais metaissekundės|sekundžių|sekundžių|sekundėsminutės|minučių|minučių|minutėsvalandos|valandų|valandų|valandosdienos|dienų|dienų|dienossavaitės|savaičių|savaičių|savaitėsmėnesio|mėnesių|mėnesių|mėnesioketvirčio|ketvirčių|ketvirčių|ketvirčiometų|metų|metų|metų"

comptime REL_EN = 0
comptime REL_DE = 1
comptime REL_FR = 2
comptime REL_ES = 3
comptime REL_IT = 4
comptime REL_PT = 5
comptime REL_NL = 6
comptime REL_PL = 7
comptime REL_RU = 8
comptime REL_UK = 9
comptime REL_CS = 10
comptime REL_SK = 11
comptime REL_HR = 12
comptime REL_SR = 13
comptime REL_RO = 14
comptime REL_HU = 15
comptime REL_FI = 16
comptime REL_SV = 17
comptime REL_NB = 18
comptime REL_DA = 19
comptime REL_EL = 20
comptime REL_TR = 21
comptime REL_AR = 22
comptime REL_HE = 23
comptime REL_HI = 24
comptime REL_TH = 25
comptime REL_VI = 26
comptime REL_ID = 27
comptime REL_MS = 28
comptime REL_JA = 29
comptime REL_KO = 30
comptime REL_ZH = 31
comptime REL_ZH_HANT = 32
comptime REL_CA = 33
comptime REL_BG = 34
comptime REL_LT = 35


@fieldwise_init
struct Span(Copyable, ImplicitlyCopyable):
    """Half-open byte span into `REL_POOL`."""

    var lo: Int
    var hi: Int


@fieldwise_init
struct RelativeLocale(Copyable):
    """Compact `|`-delimited relative time strings for one language, backed by `REL_POOL`.

    `units` holds 8 entries in `RelativeUnit` order (`Second..Year`): an invariant noun, `one|other`, or
    `one|few|many|other`. `days` has 5 slots (-2..+2), the others 3 slots (-1..+1).
    """

    var future: Span
    var past: Span
    var units: List[Span]
    var now: Span
    var days: Span
    var weeks: Span
    var months: Span
    var quarters: Span
    var years: Span


def pool_str(span: Span) -> String:
    return String(REL_POOL[byte = span.lo : span.hi])


def split_pipe(s: String) -> List[String]:
    """Splits on '|' keeping empty pieces (Rust `split('|')`)."""
    var out = List[String]()
    var bytes = s.as_bytes()
    var start = 0
    for i in range(len(bytes) + 1):
        if i == len(bytes) or bytes[i] == 124:
            out.append(String(s[byte=start:i]))
            start = i + 1
    return out^


def nth(packed: String, index: Int) -> Optional[String]:
    var parts = split_pipe(packed)
    if index < len(parts):
        return Optional[String](parts[index])
    return None


def tri(packed: String, value: Int) -> Optional[String]:
    if value == -1:
        return nth(packed, 0)
    if value == 0:
        return nth(packed, 1)
    if value == 1:
        return nth(packed, 2)
    return None


def future(loc: RelativeLocale) -> String:
    return pool_str(loc.future)


def past(loc: RelativeLocale) -> String:
    return pool_str(loc.past)


def auto_term(loc: RelativeLocale, value: Int, unit: Int) -> Optional[String]:
    """Named `Auto` term for `value` of `unit`, or None (empty terms count as None)."""
    var candidate: Optional[String] = None
    if unit == UNIT_SECOND:
        if value == 0:
            candidate = Optional[String](pool_str(loc.now))
    elif unit == UNIT_DAY:
        var days = pool_str(loc.days)
        if value >= -2 and value <= 2:
            candidate = nth(days, value + 2)
    elif unit == UNIT_WEEK:
        candidate = tri(pool_str(loc.weeks), value)
    elif unit == UNIT_MONTH:
        candidate = tri(pool_str(loc.months), value)
    elif unit == UNIT_QUARTER:
        candidate = tri(pool_str(loc.quarters), value)
    elif unit == UNIT_YEAR:
        candidate = tri(pool_str(loc.years), value)
    if candidate and candidate.value().byte_length() > 0:
        return candidate
    return None


def unit_noun(loc: RelativeLocale, unit: Int, cat: Int) -> String:
    return select_unit_noun(pool_str(loc.units[unit]), cat)


def select_unit_noun(packed: String, cat: Int) -> String:
    var p = split_pipe(packed)
    if len(p) == 1:
        return p[0]
    if len(p) == 2:
        return p[0] if cat == PLURAL_ONE else p[1]
    if len(p) == 4:
        if cat == PLURAL_ONE:
            return p[0]
        if cat == PLURAL_FEW:
            return p[1]
        if cat == PLURAL_MANY:
            return p[2]
        return p[3]
    return packed


def relative_locales() -> List[RelativeLocale]:
    """All 36 locale entries, indexed by the `REL_*` ids (upstream ALL order)."""
    var t = List[RelativeLocale]()
    t.append(RelativeLocale(Span(0, 10), Span(10, 21), [Span(178, 192), Span(192, 206), Span(206, 216), Span(216, 224), Span(224, 234), Span(234, 246), Span(246, 262), Span(262, 272)], Span(21, 24), Span(24, 50), Span(50, 79), Span(79, 111), Span(111, 149), Span(149, 178)))
    t.append(RelativeLocale(Span(0, 10), Span(272, 283), [Span(499, 515), Span(515, 529), Span(529, 543), Span(543, 552), Span(552, 564), Span(564, 577), Span(577, 594), Span(594, 605)], Span(283, 288), Span(288, 331), Span(331, 370), Span(370, 412), Span(412, 460), Span(460, 499)))
    t.append(RelativeLocale(Span(605, 617), Span(617, 631), [Span(898, 914), Span(192, 206), Span(914, 926), Span(926, 936), Span(936, 952), Span(952, 961), Span(961, 981), Span(981, 987)], Span(631, 641), Span(641, 691), Span(691, 746), Span(746, 789), Span(789, 844), Span(844, 898)))
    t.append(RelativeLocale(Span(987, 1004), Span(1004, 1016), [Span(1243, 1259), Span(1259, 1273), Span(1273, 1283), Span(1283, 1293), Span(1293, 1307), Span(1307, 1316), Span(961, 981), Span(1316, 1326)], Span(1016, 1021), Span(1021, 1061), Span(1061, 1108), Span(1108, 1146), Span(1146, 1202), Span(1202, 1243)))
    t.append(RelativeLocale(Span(1326, 1337), Span(1337, 1347), [Span(1571, 1586), Span(1586, 1599), Span(1599, 1606), Span(1606, 1619), Span(1619, 1638), Span(1638, 1647), Span(1647, 1666), Span(1666, 1675)], Span(1347, 1350), Span(1350, 1392), Span(1392, 1444), Span(1444, 1481), Span(1481, 1533), Span(1533, 1571)))
    t.append(RelativeLocale(Span(1675, 1685), Span(1685, 1696), [Span(1243, 1259), Span(1259, 1273), Span(1273, 1283), Span(1909, 1917), Span(1293, 1307), Span(1917, 1927), Span(961, 981), Span(1927, 1935)], Span(1696, 1701), Span(1701, 1747), Span(1747, 1789), Span(1789, 1825), Span(1825, 1876), Span(1876, 1909)))
    t.append(RelativeLocale(Span(1935, 1947), Span(1947, 1962), [Span(2159, 2175), Span(2175, 2189), Span(2189, 2196), Span(2196, 2205), Span(2205, 2215), Span(2215, 2228), Span(2228, 2246), Span(2246, 2255)], Span(1962, 1964), Span(1964, 2010), Span(2010, 2045), Span(2045, 2083), Span(2083, 2127), Span(2127, 2159)))
    t.append(RelativeLocale(Span(2255, 2265), Span(2265, 2277), [Span(2540, 2571), Span(2571, 2598), Span(2598, 2629), Span(2629, 2648), Span(2648, 2682), Span(2682, 2720), Span(2720, 2760), Span(2760, 2777)], Span(2277, 2282), Span(2282, 2325), Span(2325, 2381), Span(2381, 2440), Span(2440, 2496), Span(2496, 2540)))
    t.append(RelativeLocale(Span(2777, 2795), Span(2795, 2813), [Span(3271, 3328), Span(3328, 3377), Span(3377, 3412), Span(3412, 3443), Span(3443, 3494), Span(3494, 3545), Span(3545, 3612), Span(3612, 3643)], Span(2813, 2825), Span(2825, 2905), Span(2905, 3001), Span(3001, 3091), Span(3091, 3193), Span(3193, 3271)))
    t.append(RelativeLocale(Span(2777, 2795), Span(3643, 3659), [Span(4078, 4135), Span(4135, 4192), Span(4192, 4241), Span(4241, 4272), Span(4272, 4321), Span(4321, 4374), Span(4374, 4441), Span(4441, 4476)], Span(3659, 3669), Span(3669, 3751), Span(3751, 3832), Span(3832, 3919), Span(3919, 4018), Span(4018, 4078)))
    t.append(RelativeLocale(Span(2255, 2265), Span(4476, 4489), [Span(4726, 4756), Span(4756, 4782), Span(4782, 4808), Span(4808, 4824), Span(4824, 4852), Span(4852, 4887), Span(4887, 4898), Span(4898, 4915)], Span(4489, 4494), Span(4494, 4538), Span(4538, 4583), Span(4583, 4631), Span(4631, 4690), Span(4690, 4726)))
    t.append(RelativeLocale(Span(4915, 4924), Span(4924, 4936), [Span(5155, 5186), Span(5186, 5216), Span(5216, 5243), Span(5243, 5261), Span(5261, 5300), Span(5300, 5331), Span(5331, 5378), Span(5378, 5397)], Span(2277, 2282), Span(4936, 4975), Span(4975, 5026), Span(5026, 5068), Span(5068, 5122), Span(5122, 5155)))
    t.append(RelativeLocale(Span(2255, 2265), Span(5397, 5410), [Span(5627, 5658), Span(5658, 5685), Span(5685, 5703), Span(5703, 5721), Span(5721, 5749), Span(5749, 5779), Span(5779, 5813), Span(5813, 5840)], Span(5410, 5413), Span(5413, 5453), Span(5453, 5496), Span(5496, 5539), Span(5539, 5585), Span(5585, 5627)))
    t.append(RelativeLocale(Span(5840, 5852), Span(5852, 5866), [Span(6258, 6317), Span(6317, 6366), Span(6366, 6399), Span(6399, 6432), Span(6432, 6483), Span(6483, 6532), Span(6532, 6597), Span(6597, 6648)], Span(5866, 5874), Span(5874, 5942), Span(5942, 6015), Span(6015, 6094), Span(6094, 6185), Span(6185, 6258)))
    t.append(RelativeLocale(Span(6648, 6661), Span(6661, 6673), [Span(6906, 6922), Span(6922, 6934), Span(6934, 6942), Span(6942, 6949), Span(6949, 6975), Span(6975, 6985), Span(6985, 7004), Span(7004, 7010)], Span(6673, 6677), Span(6677, 6714), Span(6714, 6778), Span(6778, 6818), Span(6818, 6871), Span(6871, 6906)))
    t.append(RelativeLocale(Span(7010, 7024), Span(7024, 7040), [Span(7260, 7270), Span(7270, 7274), Span(7274, 7278), Span(7278, 7281), Span(7281, 7285), Span(7285, 7291), Span(7291, 7300), Span(7300, 7303)], Span(7040, 7044), Span(7044, 7085), Span(7085, 7124), Span(7124, 7169), Span(7169, 7223), Span(7223, 7260)))
    t.append(RelativeLocale(Span(7303, 7320), Span(7320, 7334), [Span(7581, 7598), Span(7598, 7615), Span(7615, 7628), Span(7628, 7645), Span(7645, 7658), Span(7658, 7677), Span(7677, 7710), Span(7710, 7723)], Span(7334, 7337), Span(7337, 7391), Span(7391, 7436), Span(7436, 7475), Span(7475, 7543), Span(7543, 7581)))
    t.append(RelativeLocale(Span(7723, 7733), Span(7733, 7751), [Span(7946, 7961), Span(7961, 7974), Span(7974, 7986), Span(7986, 7995), Span(7995, 8007), Span(8007, 8022), Span(8022, 8037), Span(8037, 8044)], Span(1962, 1964), Span(7751, 7798), Span(7798, 7836), Span(7836, 7878), Span(7878, 7923), Span(7923, 7946)))
    t.append(RelativeLocale(Span(7723, 7733), Span(8044, 8061), [Span(7946, 7961), Span(8250, 8265), Span(8265, 8275), Span(8275, 8284), Span(8284, 8292), Span(8292, 8307), Span(8307, 8324), Span(8037, 8044)], Span(8061, 8064), Span(8064, 8109), Span(8109, 8141), Span(8141, 8183), Span(8183, 8228), Span(8228, 8250)))
    t.append(RelativeLocale(Span(7723, 7733), Span(8044, 8061), [Span(7946, 7961), Span(8465, 8479), Span(8265, 8275), Span(8479, 8487), Span(8487, 8495), Span(8292, 8307), Span(8307, 8324), Span(8037, 8044)], Span(1962, 1964), Span(8064, 8109), Span(8324, 8355), Span(8355, 8395), Span(8395, 8438), Span(8438, 8465)))
    t.append(RelativeLocale(Span(8495, 8507), Span(8507, 8530), [Span(8934, 8983), Span(8983, 9004), Span(9004, 9019), Span(9019, 9042), Span(9042, 9077), Span(9077, 9096), Span(9096, 9125), Span(9125, 9140)], Span(8530, 8538), Span(8538, 8602), Span(8602, 8708), Span(8708, 8796), Span(8796, 8891), Span(8891, 8934)))
    t.append(RelativeLocale(Span(9140, 9153), Span(9153, 9166), [Span(9349, 9355), Span(9355, 9361), Span(9361, 9365), Span(9365, 9369), Span(9369, 9374), Span(9374, 9376), Span(9376, 9383), Span(9383, 9387)], Span(9166, 9172), Span(9172, 9215), Span(9215, 9250), Span(9250, 9276), Span(9276, 9317), Span(9317, 9349)))
    t.append(RelativeLocale(Span(9387, 9403), Span(9403, 9417), [Span(9757, 9778), Span(9778, 9799), Span(9799, 9818), Span(9818, 9833), Span(9833, 9856), Span(9856, 9871), Span(9871, 9902), Span(9902, 9919)], Span(9417, 9425), Span(9425, 9481), Span(9481, 9558), Span(9558, 9623), Span(9623, 9688), Span(9688, 9757)))
    t.append(RelativeLocale(Span(9919, 9935), Span(9935, 9951), [Span(10214, 10235), Span(10235, 10250), Span(10250, 10265), Span(10265, 10280), Span(10280, 10301), Span(10301, 10322), Span(10322, 10347), Span(10347, 10362)], Span(9951, 9961), Span(9961, 10013), Span(10013, 10061), Span(10061, 10109), Span(10109, 10168), Span(10168, 10214)))
    t.append(RelativeLocale(Span(10362, 10379), Span(10379, 10399), [Span(10793, 10808), Span(10808, 10820), Span(10820, 10832), Span(10832, 10841), Span(10841, 10859), Span(10859, 10874), Span(10874, 10892), Span(10892, 10904)], Span(10399, 10405), Span(10405, 10470), Span(10470, 10562), Span(10562, 10627), Span(10627, 10719), Span(10719, 10793)))
    t.append(RelativeLocale(Span(10904, 10927), Span(10927, 10961), [Span(11462, 11480), Span(11480, 11492), Span(11492, 11513), Span(11513, 11522), Span(11522, 11543), Span(11543, 11558), Span(11558, 11576), Span(11576, 11582)], Span(10961, 10979), Span(10979, 11106), Span(11106, 11213), Span(11213, 11302), Span(11302, 11400), Span(11400, 11462)))
    t.append(RelativeLocale(Span(11582, 11599), Span(11599, 11615), [Span(11808, 11813), Span(11813, 11818), Span(11818, 11823), Span(11823, 11828), Span(11828, 11834), Span(11834, 11840), Span(11840, 11844), Span(11844, 11848)], Span(11615, 11625), Span(11625, 11671), Span(11671, 11709), Span(11709, 11747), Span(11747, 11779), Span(11779, 11808)))
    t.append(RelativeLocale(Span(11848, 11861), Span(11861, 11878), [Span(12073, 12078), Span(12078, 12083), Span(12083, 12086), Span(12086, 12090), Span(12090, 12096), Span(12096, 12101), Span(12101, 12108), Span(12108, 12113)], Span(11878, 11886), Span(11886, 11926), Span(11926, 11961), Span(11961, 11998), Span(11998, 12041), Span(12041, 12073)))
    t.append(RelativeLocale(Span(11848, 11861), Span(12113, 12125), [Span(9361, 9365), Span(12239, 12244), Span(12083, 12086), Span(12086, 12090), Span(12090, 12096), Span(12096, 12101), Span(12244, 12254), Span(12108, 12113)], Span(11878, 11886), Span(12125, 12160), Span(11926, 11961), Span(12160, 12192), Span(12192, 12239), Span(12041, 12073)))
    t.append(RelativeLocale(Span(12254, 12264), Span(12264, 12274), [Span(12415, 12418), Span(12418, 12421), Span(12421, 12427), Span(12427, 12430), Span(12430, 12436), Span(12436, 12442), Span(12442, 12451), Span(12451, 12454)], Span(12274, 12277), Span(12277, 12317), Span(12317, 12337), Span(12337, 12357), Span(12357, 12395), Span(12395, 12415)))
    t.append(RelativeLocale(Span(12454, 12464), Span(12464, 12474), [Span(12640, 12643), Span(12643, 12646), Span(12646, 12652), Span(12652, 12655), Span(12655, 12658), Span(12658, 12664), Span(12664, 12670), Span(12670, 12673)], Span(12474, 12480), Span(12480, 12517), Span(12517, 12548), Span(12548, 12579), Span(12579, 12620), Span(12620, 12640)))
    t.append(RelativeLocale(Span(12673, 12682), Span(12682, 12691), [Span(12826, 12832), Span(12832, 12838), Span(12838, 12844), Span(12844, 12847), Span(12847, 12850), Span(12850, 12856), Span(12856, 12865), Span(12451, 12454)], Span(12691, 12697), Span(12697, 12731), Span(12731, 12751), Span(12751, 12777), Span(12777, 12806), Span(12806, 12826)))
    t.append(RelativeLocale(Span(12254, 12264), Span(12264, 12274), [Span(12415, 12418), Span(12983, 12989), Span(12989, 12995), Span(12844, 12847), Span(12995, 12998), Span(12998, 13004), Span(13004, 13007), Span(12451, 12454)], Span(12865, 12871), Span(12871, 12905), Span(12905, 12925), Span(12925, 12954), Span(12954, 12983), Span(12806, 12826)))
    t.append(RelativeLocale(Span(13007, 13026), Span(13026, 13036), [Span(13265, 13277), Span(13277, 13289), Span(13289, 13299), Span(13299, 13307), Span(13307, 13323), Span(13323, 13332), Span(961, 981), Span(13332, 13340)], Span(13036, 13039), Span(13039, 13082), Span(13082, 13134), Span(13134, 13172), Span(13172, 13228), Span(13228, 13265)))
    t.append(RelativeLocale(Span(13340, 13356), Span(13356, 13374), [Span(13804, 13833), Span(13833, 13858), Span(13858, 13873), Span(13873, 13886), Span(13886, 13915), Span(13915, 13938), Span(13938, 13979), Span(13979, 14004)], Span(13374, 13382), Span(13382, 13444), Span(13444, 13535), Span(13535, 13610), Span(13610, 13719), Span(13719, 13804)))
    t.append(RelativeLocale(Span(14004, 14014), Span(14014, 14028), [Span(14265, 14308), Span(14308, 14345), Span(14345, 14380), Span(14380, 14407), Span(14407, 14448), Span(14448, 14485), Span(14485, 14530), Span(14530, 14553)], Span(14028, 14033), Span(14033, 14069), Span(14069, 14119), Span(14119, 14167), Span(14167, 14218), Span(14218, 14265)))

    return t^


def lookup(tag: String) -> Int:
    var norm = normalize_parts(tag)
    var lang = norm.lang
    if lang == "zh":
        var hant = norm.script == "hant" or norm.region == "tw" or norm.region == "hk" or norm.region == "mo"
        return REL_ZH_HANT if hant else REL_ZH
    if lang == "en":
        return REL_EN
    if lang == "de":
        return REL_DE
    if lang == "fr":
        return REL_FR
    if lang == "es":
        return REL_ES
    if lang == "it":
        return REL_IT
    if lang == "pt":
        return REL_PT
    if lang == "nl":
        return REL_NL
    if lang == "pl":
        return REL_PL
    if lang == "ru":
        return REL_RU
    if lang == "uk":
        return REL_UK
    if lang == "cs":
        return REL_CS
    if lang == "sk":
        return REL_SK
    if lang == "hr":
        return REL_HR
    if lang == "sr":
        return REL_SR
    if lang == "ro":
        return REL_RO
    if lang == "hu":
        return REL_HU
    if lang == "fi":
        return REL_FI
    if lang == "sv":
        return REL_SV
    if lang == "nb" or lang == "nn" or lang == "no":
        return REL_NB
    if lang == "da":
        return REL_DA
    if lang == "el":
        return REL_EL
    if lang == "tr":
        return REL_TR
    if lang == "ar":
        return REL_AR
    if lang == "he" or lang == "iw":
        return REL_HE
    if lang == "hi":
        return REL_HI
    if lang == "th":
        return REL_TH
    if lang == "vi":
        return REL_VI
    if lang == "id" or lang == "in":
        return REL_ID
    if lang == "ms":
        return REL_MS
    if lang == "ja":
        return REL_JA
    if lang == "ko":
        return REL_KO
    if lang == "ca":
        return REL_CA
    if lang == "bg":
        return REL_BG
    if lang == "lt":
        return REL_LT
    return REL_EN
