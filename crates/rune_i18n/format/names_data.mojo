# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/format/names_data.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact CLDR month, weekday, day-period, and date-layout tables.

All locale entries store byte spans into one deduplicated UTF-8 pool (`NAMES_POOL`), so the
tables are plain data with no per-name allocation until a caller asks for a string.

Port notes: the Rust `&'static` references become locale ids (`LOC_*`, index into `locales()`);
`lookup` returns the id, so pointer equality in the upstream tests becomes id equality.
`trim` only strips ASCII whitespace. Wrapping FNV arithmetic is written out by hand (see tests).
"""

from rune_core.locale import NameWidth

comptime NAMES_POOL = "January|February|March|April|May|June|July|August|September|October|November|DecemberJan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|DecJ|F|M|A|M|J|J|A|S|O|N|DSunday|Monday|Tuesday|Wednesday|Thursday|Friday|SaturdaySun|Mon|Tue|Wed|Thu|Fri|SatSu|Mo|Tu|We|Th|Fr|SaS|M|T|W|T|F|SAMPMJanuar|Februar|März|April|Mai|Juni|Juli|August|September|Oktober|November|DezemberJan.|Feb.|März|Apr.|Mai|Juni|Juli|Aug.|Sept.|Okt.|Nov.|Dez.Sonntag|Montag|Dienstag|Mittwoch|Donnerstag|Freitag|SamstagSo.|Mo.|Di.|Mi.|Do.|Fr.|Sa.So|Mo|Di|Mi|Do|Fr|SaS|M|D|M|D|F|Sjanvier|février|mars|avril|mai|juin|juillet|août|septembre|octobre|novembre|décembrejanv.|févr.|mars|avr.|mai|juin|juil.|août|sept.|oct.|nov.|déc.dimanche|lundi|mardi|mercredi|jeudi|vendredi|samedidim.|lun.|mar.|mer.|jeu.|ven.|sam.di|lu|ma|me|je|ve|saD|L|M|M|J|V|Senero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|octubre|noviembre|diciembreene|feb|mar|abr|may|jun|jul|ago|sept|oct|nov|dicE|F|M|A|M|J|J|A|S|O|N|Ddomingo|lunes|martes|miércoles|jueves|viernes|sábadodom|lun|mar|mié|jue|vie|sábDO|LU|MA|MI|JU|VI|SAD|L|M|X|J|V|Sa. m.p. m.gennaio|febbraio|marzo|aprile|maggio|giugno|luglio|agosto|settembre|ottobre|novembre|dicembregen|feb|mar|apr|mag|giu|lug|ago|set|ott|nov|dicG|F|M|A|M|G|L|A|S|O|N|Ddomenica|lunedì|martedì|mercoledì|giovedì|venerdì|sabatodom|lun|mar|mer|gio|ven|sabD|L|M|M|G|V|Sjaneiro|fevereiro|março|abril|maio|junho|julho|agosto|setembro|outubro|novembro|dezembrojan.|fev.|mar.|abr.|mai.|jun.|jul.|ago.|set.|out.|nov.|dez.domingo|segunda-feira|terça-feira|quarta-feira|quinta-feira|sexta-feira|sábadodom.|seg.|ter.|qua.|qui.|sex.|sáb.D|S|T|Q|Q|S|Sjanuari|februari|maart|april|mei|juni|juli|augustus|september|oktober|november|decemberjan|feb|mrt|apr|mei|jun|jul|aug|sep|okt|nov|deczondag|maandag|dinsdag|woensdag|donderdag|vrijdag|zaterdagzo|ma|di|wo|do|vr|zaZ|M|D|W|D|V|Za.m.p.m.styczeń|luty|marzec|kwiecień|maj|czerwiec|lipiec|sierpień|wrzesień|październik|listopad|grudzieństy|lut|mar|kwi|maj|cze|lip|sie|wrz|paź|lis|gruS|L|M|K|M|C|L|S|W|P|L|Gniedziela|poniedziałek|wtorek|środa|czwartek|piątek|sobotaniedz.|pon.|wt.|śr.|czw.|pt.|sob.ndz|pon|wt|śr|czw|pt|sobN|P|W|Ś|C|P|Sstycznia|lutego|marca|kwietnia|maja|czerwca|lipca|sierpnia|września|października|listopada|grudniaянварь|февраль|март|апрель|май|июнь|июль|август|сентябрь|октябрь|ноябрь|декабрьянв.|февр.|мар.|апр.|май|июн.|июл.|авг.|сент.|окт.|нояб.|дек.Я|Ф|М|А|М|И|И|А|С|О|Н|Двоскресенье|понедельник|вторник|среда|четверг|пятница|субботавс|пн|вт|ср|чт|пт|сбВ|П|В|С|Ч|П|Сянваря|февраля|марта|апреля|мая|июня|июля|августа|сентября|октября|ноября|декабрясічень|лютий|березень|квітень|травень|червень|липень|серпень|вересень|жовтень|листопад|груденьсіч.|лют.|бер.|квіт.|трав.|черв.|лип.|серп.|вер.|жовт.|лист.|груд.С|Л|Б|К|Т|Ч|Л|С|В|Ж|Л|Гнеділя|понеділок|вівторок|середа|четвер|п’ятниця|суботанд|пн|вт|ср|чт|пт|сбН|П|В|С|Ч|П|Сдпппсічня|лютого|березня|квітня|травня|червня|липня|серпня|вересня|жовтня|листопада|грудняleden|únor|březen|duben|květen|červen|červenec|srpen|září|říjen|listopad|prosinecled|úno|bře|dub|kvě|čvn|čvc|srp|zář|říj|lis|pro1|2|3|4|5|6|7|8|9|10|11|12neděle|pondělí|úterý|středa|čtvrtek|pátek|sobotane|po|út|st|čt|pá|soN|P|Ú|S|Č|P|Sdop.odp.ledna|února|března|dubna|května|června|července|srpna|září|října|listopadu|prosincejanuár|február|marec|apríl|máj|jún|júl|august|september|október|november|decemberjan|feb|mar|apr|máj|jún|júl|aug|sep|okt|nov|decj|f|m|a|m|j|j|a|s|o|n|dnedeľa|pondelok|utorok|streda|štvrtok|piatok|sobotane|po|ut|st|št|pi|son|p|u|s|š|p|sjanuára|februára|marca|apríla|mája|júna|júla|augusta|septembra|októbra|novembra|decembrasiječanj|veljača|ožujak|travanj|svibanj|lipanj|srpanj|kolovoz|rujan|listopad|studeni|prosinacsij|velj|ožu|tra|svi|lip|srp|kol|ruj|lis|stu|pro1.|2.|3.|4.|5.|6.|7.|8.|9.|10.|11.|12.nedjelja|ponedjeljak|utorak|srijeda|četvrtak|petak|subotaned|pon|uto|sri|čet|pet|subN|P|U|S|Č|P|Ssiječnja|veljače|ožujka|travnja|svibnja|lipnja|srpnja|kolovoza|rujna|listopada|studenoga|prosincaјануар|фебруар|март|април|мај|јун|јул|август|септембар|октобар|новембар|децембарјан|феб|мар|апр|мај|јун|јул|авг|сеп|окт|нов|децј|ф|м|а|м|ј|ј|а|с|о|н|днедеља|понедељак|уторак|среда|четвртак|петак|суботанед|пон|уто|сре|чет|пет|субне|по|ут|ср|че|пе|сун|п|у|с|ч|п|сianuarie|februarie|martie|aprilie|mai|iunie|iulie|august|septembrie|octombrie|noiembrie|decembrieian.|feb.|mar.|apr.|mai|iun.|iul.|aug.|sept.|oct.|nov.|dec.I|F|M|A|M|I|I|A|S|O|N|Dduminică|luni|marți|miercuri|joi|vineri|sâmbătădum.|lun.|mar.|mie.|joi|vin.|sâm.du.|lu.|ma.|mi.|joi|vi.|sâ.január|február|március|április|május|június|július|augusztus|szeptember|október|november|decemberjan.|febr.|márc.|ápr.|máj.|jún.|júl.|aug.|szept.|okt.|nov.|dec.J|F|M|Á|M|J|J|A|Sz|O|N|Dvasárnap|hétfő|kedd|szerda|csütörtök|péntek|szombatV|H|K|Sze|Cs|P|SzoV|H|K|Sz|Cs|P|Szde.du.tammikuu|helmikuu|maaliskuu|huhtikuu|toukokuu|kesäkuu|heinäkuu|elokuu|syyskuu|lokakuu|marraskuu|joulukuutammi|helmi|maalis|huhti|touko|kesä|heinä|elo|syys|loka|marras|jouluT|H|M|H|T|K|H|E|S|L|M|Jsunnuntai|maanantai|tiistai|keskiviikko|torstai|perjantai|lauantaisu|ma|ti|ke|to|pe|laS|M|T|K|T|P|Lap.ip.tammikuuta|helmikuuta|maaliskuuta|huhtikuuta|toukokuuta|kesäkuuta|heinäkuuta|elokuuta|syyskuuta|lokakuuta|marraskuuta|joulukuutajanuari|februari|mars|april|maj|juni|juli|augusti|september|oktober|november|decemberjan.|feb.|mars|apr.|maj|juni|juli|aug.|sep.|okt.|nov.|dec.söndag|måndag|tisdag|onsdag|torsdag|fredag|lördagsön|mån|tis|ons|tors|fre|lörsö|må|ti|on|to|fr|löS|M|T|O|T|F|Lfmemjanuar|februar|mars|april|mai|juni|juli|august|september|oktober|november|desemberjan.|feb.|mar.|apr.|mai|jun.|jul.|aug.|sep.|okt.|nov.|des.søndag|mandag|tirsdag|onsdag|torsdag|fredag|lørdagsøn.|man.|tir.|ons.|tor.|fre.|lør.sø.|ma.|ti.|on.|to.|fr.|lø.januar|februar|marts|april|maj|juni|juli|august|september|oktober|november|decemberjan.|feb.|mar.|apr.|maj|jun.|jul.|aug.|sep.|okt.|nov.|dec.sø|ma|ti|on|to|fr|løΙανουάριος|Φεβρουάριος|Μάρτιος|Απρίλιος|Μάιος|Ιούνιος|Ιούλιος|Αύγουστος|Σεπτέμβριος|Οκτώβριος|Νοέμβριος|ΔεκέμβριοςΙαν|Φεβ|Μάρ|Απρ|Μάι|Ιούν|Ιούλ|Αύγ|Σεπ|Οκτ|Νοέ|ΔεκΙ|Φ|Μ|Α|Μ|Ι|Ι|Α|Σ|Ο|Ν|ΔΚυριακή|Δευτέρα|Τρίτη|Τετάρτη|Πέμπτη|Παρασκευή|ΣάββατοΚυρ|Δευ|Τρί|Τετ|Πέμ|Παρ|ΣάβΚυ|Δε|Τρ|Τε|Πέ|Πα|ΣάΚ|Δ|Τ|Τ|Π|Π|Σπ.μ.μ.μ.Ιανουαρίου|Φεβρουαρίου|Μαρτίου|Απριλίου|Μαΐου|Ιουνίου|Ιουλίου|Αυγούστου|Σεπτεμβρίου|Οκτωβρίου|Νοεμβρίου|ΔεκεμβρίουOcak|Şubat|Mart|Nisan|Mayıs|Haziran|Temmuz|Ağustos|Eylül|Ekim|Kasım|AralıkOca|Şub|Mar|Nis|May|Haz|Tem|Ağu|Eyl|Eki|Kas|AraO|Ş|M|N|M|H|T|A|E|E|K|APazar|Pazartesi|Salı|Çarşamba|Perşembe|Cuma|CumartesiPaz|Pzt|Sal|Çar|Per|Cum|CmtPa|Pt|Sa|Ça|Pe|Cu|CtP|P|S|Ç|P|C|CÖÖÖSيناير|فبراير|مارس|أبريل|مايو|يونيو|يوليو|أغسطس|سبتمبر|أكتوبر|نوفمبر|ديسمبري|ف|م|أ|و|ن|ل|غ|س|ك|ب|دالأحد|الاثنين|الثلاثاء|الأربعاء|الخميس|الجمعة|السبتأحد|اثنين|ثلاثاء|أربعاء|خميس|جمعة|سبتح|ن|ث|ر|خ|ج|سصمינואר|פברואר|מרץ|אפריל|מאי|יוני|יולי|אוגוסט|ספטמבר|אוקטובר|נובמבר|דצמברינו׳|פבר׳|מרץ|אפר׳|מאי|יוני|יולי|אוג׳|ספט׳|אוק׳|נוב׳|דצמ׳יום ראשון|יום שני|יום שלישי|יום רביעי|יום חמישי|יום שישי|יום שבתיום א׳|יום ב׳|יום ג׳|יום ד׳|יום ה׳|יום ו׳|שבתא׳|ב׳|ג׳|ד׳|ה׳|ו׳|ש׳לפנה״צאחה״צजनवरी|फ़रवरी|मार्च|अप्रैल|मई|जून|जुलाई|अगस्त|सितंबर|अक्तूबर|नवंबर|दिसंबरजन॰|फ़र॰|मार्च|अप्रैल|मई|जून|जुल॰|अग॰|सित॰|अक्तू॰|नवं॰|दिस॰ज|फ़|मा|अ|म|जू|जु|अ|सि|अ|न|दिरविवार|सोमवार|मंगलवार|बुधवार|गुरुवार|शुक्रवार|शनिवाररवि|सोम|मंगल|बुध|गुरु|शुक्र|शनिर|सो|मं|बु|गु|शु|शampmมกราคม|กุมภาพันธ์|มีนาคม|เมษายน|พฤษภาคม|มิถุนายน|กรกฎาคม|สิงหาคม|กันยายน|ตุลาคม|พฤศจิกายน|ธันวาคมม.ค.|ก.พ.|มี.ค.|เม.ย.|พ.ค.|มิ.ย.|ก.ค.|ส.ค.|ก.ย.|ต.ค.|พ.ย.|ธ.ค.วันอาทิตย์|วันจันทร์|วันอังคาร|วันพุธ|วันพฤหัสบดี|วันศุกร์|วันเสาร์อา.|จ.|อ.|พ.|พฤ.|ศ.|ส.อา|จ|อ|พ|พฤ|ศ|สก่อนเที่ยงหลังเที่ยงTháng 1|Tháng 2|Tháng 3|Tháng 4|Tháng 5|Tháng 6|Tháng 7|Tháng 8|Tháng 9|Tháng 10|Tháng 11|Tháng 12Thg 1|Thg 2|Thg 3|Thg 4|Thg 5|Thg 6|Thg 7|Thg 8|Thg 9|Thg 10|Thg 11|Thg 12Chủ Nhật|Thứ Hai|Thứ Ba|Thứ Tư|Thứ Năm|Thứ Sáu|Thứ BảyCN|Th 2|Th 3|Th 4|Th 5|Th 6|Th 7CN|T2|T3|T4|T5|T6|T7SACHJanuari|Februari|Maret|April|Mei|Juni|Juli|Agustus|September|Oktober|November|DesemberJan|Feb|Mar|Apr|Mei|Jun|Jul|Agu|Sep|Okt|Nov|DesMinggu|Senin|Selasa|Rabu|Kamis|Jumat|SabtuMin|Sen|Sel|Rab|Kam|Jum|SabM|S|S|R|K|J|SJanuari|Februari|Mac|April|Mei|Jun|Julai|Ogos|September|Oktober|November|DisemberJan|Feb|Mac|Apr|Mei|Jun|Jul|Ogo|Sep|Okt|Nov|DisJ|F|M|A|M|J|J|O|S|O|N|DAhad|Isnin|Selasa|Rabu|Khamis|Jumaat|SabtuAhd|Isn|Sel|Rab|Kha|Jum|SabAh|Is|Se|Ra|Kh|Ju|SaA|I|S|R|K|J|SPGPTG1月|2月|3月|4月|5月|6月|7月|8月|9月|10月|11月|12月日曜日|月曜日|火曜日|水曜日|木曜日|金曜日|土曜日日|月|火|水|木|金|土午前午後1월|2월|3월|4월|5월|6월|7월|8월|9월|10월|11월|12월일요일|월요일|화요일|수요일|목요일|금요일|토요일일|월|화|수|목|금|토오전오후一月|二月|三月|四月|五月|六月|七月|八月|九月|十月|十一月|十二月星期日|星期一|星期二|星期三|星期四|星期五|星期六周日|周一|周二|周三|周四|周五|周六日|一|二|三|四|五|六上午下午週日|週一|週二|週三|週四|週五|週六gener|febrer|març|abril|maig|juny|juliol|agost|setembre|octubre|novembre|desembregen.|febr.|març|abr.|maig|juny|jul.|ag.|set.|oct.|nov.|des.GN|FB|MÇ|AB|MG|JN|JL|AG|ST|OC|NV|DSdiumenge|dilluns|dimarts|dimecres|dijous|divendres|dissabtedg.|dl.|dt.|dc.|dj.|dv.|ds.dg|dl|dt|dc|dj|dv|dsde gener|de febrer|de març|d’abril|de maig|de juny|de juliol|d’agost|de setembre|d’octubre|de novembre|de desembreянуари|февруари|март|април|май|юни|юли|август|септември|октомври|ноември|декемврияну|фев|март|апр|май|юни|юли|авг|сеп|окт|ное|декя|ф|м|а|м|ю|ю|а|с|о|н|днеделя|понеделник|вторник|сряда|четвъртък|петък|съботан|п|в|с|ч|п|спр.об.сл.об.sausis|vasaris|kovas|balandis|gegužė|birželis|liepa|rugpjūtis|rugsėjis|spalis|lapkritis|gruodissaus.|vas.|kov.|bal.|geg.|birž.|liep.|rugp.|rugs.|spal.|lapkr.|gruod.S|V|K|B|G|B|L|R|R|S|L|Gsekmadienis|pirmadienis|antradienis|trečiadienis|ketvirtadienis|penktadienis|šeštadienissk|pr|an|tr|kt|pn|štSk|Pr|An|Tr|Kt|Pn|ŠtS|P|A|T|K|P|Špriešpietpopietsausio|vasario|kovo|balandžio|gegužės|birželio|liepos|rugpjūčio|rugsėjo|spalio|lapkričio|gruodžio"

comptime LOC_EN = 0
comptime LOC_DE = 1
comptime LOC_FR = 2
comptime LOC_ES = 3
comptime LOC_IT = 4
comptime LOC_PT = 5
comptime LOC_NL = 6
comptime LOC_PL = 7
comptime LOC_RU = 8
comptime LOC_UK = 9
comptime LOC_CS = 10
comptime LOC_SK = 11
comptime LOC_HR = 12
comptime LOC_SR = 13
comptime LOC_RO = 14
comptime LOC_HU = 15
comptime LOC_FI = 16
comptime LOC_SV = 17
comptime LOC_NB = 18
comptime LOC_DA = 19
comptime LOC_EL = 20
comptime LOC_TR = 21
comptime LOC_AR = 22
comptime LOC_HE = 23
comptime LOC_HI = 24
comptime LOC_TH = 25
comptime LOC_VI = 26
comptime LOC_ID = 27
comptime LOC_MS = 28
comptime LOC_JA = 29
comptime LOC_KO = 30
comptime LOC_ZH = 31
comptime LOC_ZH_HANT = 32
comptime LOC_CA = 33
comptime LOC_BG = 34
comptime LOC_LT = 35


enum DateLayout(Copyable, ImplicitlyCopyable, Equatable):
    """Locale date-composition layout for non-numeric CLDR skeletons."""

    case EnUs
    case EnGb
    case DotDay
    case DayMonthYear
    case DeConnector
    case JaCjk
    case ZhCjk
    case KoCjk
    case HuDot
    case LtYear
    case CommaWeekdayDmy


def layout_ordinal(layout: DateLayout) -> Int:
    """Discriminant of `layout` in declaration order (the upstream `layout as u8`)."""
    match layout:
        case DateLayout.EnUs:
            return 0
        case DateLayout.EnGb:
            return 1
        case DateLayout.DotDay:
            return 2
        case DateLayout.DayMonthYear:
            return 3
        case DateLayout.DeConnector:
            return 4
        case DateLayout.JaCjk:
            return 5
        case DateLayout.ZhCjk:
            return 6
        case DateLayout.KoCjk:
            return 7
        case DateLayout.HuDot:
            return 8
        case DateLayout.LtYear:
            return 9
        case DateLayout.CommaWeekdayDmy:
            return 10


@fieldwise_init
struct Span(Copyable, ImplicitlyCopyable):
    """Half-open byte span into `NAMES_POOL`. `lo == -1` marks an absent optional field."""

    var lo: Int
    var hi: Int


@fieldwise_init
struct LocaleNames(Copyable, ImplicitlyCopyable):
    """Compact `|`-delimited CLDR calendar names for one language, backed by `NAMES_POOL`."""

    var months_wide: Span
    var months_format: Span
    var months_abbr: Span
    var months_narrow: Span
    var weekdays_wide: Span
    var weekdays_abbr: Span
    var weekdays_short: Span
    var weekdays_narrow: Span
    var am: Span
    var pm: Span
    var layout: DateLayout
    var period_before_time: Bool


def pool_str(span: Span) -> String:
    return String(NAMES_POOL[byte = span.lo : span.hi])


def span_present(span: Span) -> Bool:
    return span.lo != -1


def months_wide(loc: LocaleNames) -> String:
    return pool_str(loc.months_wide)


def months_format(loc: LocaleNames) -> Optional[String]:
    if not span_present(loc.months_format):
        return None
    return pool_str(loc.months_format)


def months_abbr(loc: LocaleNames) -> String:
    return pool_str(loc.months_abbr)


def weekdays_wide(loc: LocaleNames) -> String:
    return pool_str(loc.weekdays_wide)


def weekdays_abbr(loc: LocaleNames) -> String:
    return pool_str(loc.weekdays_abbr)


def weekdays_short(loc: LocaleNames) -> String:
    return pool_str(loc.weekdays_short)


def am(loc: LocaleNames) -> String:
    return pool_str(loc.am)


def pm(loc: LocaleNames) -> String:
    return pool_str(loc.pm)


def month_slice(loc: LocaleNames, width: NameWidth) -> String:
    if width == NameWidth.Wide:
        return months_wide(loc)
    if width == NameWidth.Abbreviated or width == NameWidth.Short:
        return months_abbr(loc)
    return pool_str(loc.months_narrow)


def weekday_slice(loc: LocaleNames, width: NameWidth) -> String:
    if width == NameWidth.Wide:
        return weekdays_wide(loc)
    if width == NameWidth.Abbreviated:
        return weekdays_abbr(loc)
    if width == NameWidth.Short:
        return weekdays_short(loc)
    return pool_str(loc.weekdays_narrow)


def locales() -> List[LocaleNames]:
    """All 36 locale entries, indexed by the `LOC_*` ids (upstream ALL order)."""
    var t = List[LocaleNames]()
    t.append(LocaleNames(Span(0, 85), Span(-1, -1), Span(85, 132), Span(132, 155), Span(155, 211), Span(211, 238), Span(238, 258), Span(258, 271), Span(271, 273), Span(273, 275), DateLayout.EnUs, False))  # 0 en

    t.append(LocaleNames(Span(275, 358), Span(-1, -1), Span(358, 418), Span(132, 155), Span(418, 477), Span(477, 504), Span(504, 524), Span(524, 537), Span(271, 273), Span(273, 275), DateLayout.DotDay, False))  # 1 de

    t.append(LocaleNames(Span(537, 624), Span(-1, -1), Span(624, 689), Span(132, 155), Span(689, 740), Span(740, 774), Span(774, 794), Span(794, 807), Span(271, 273), Span(273, 275), DateLayout.DayMonthYear, False))  # 2 fr

    t.append(LocaleNames(Span(807, 895), Span(-1, -1), Span(895, 943), Span(943, 966), Span(966, 1020), Span(1020, 1049), Span(1049, 1069), Span(1069, 1082), Span(1082, 1087), Span(1087, 1092), DateLayout.DeConnector, False))  # 3 es

    t.append(LocaleNames(Span(1092, 1185), Span(-1, -1), Span(1185, 1232), Span(1232, 1255), Span(1255, 1316), Span(1316, 1343), Span(1316, 1343), Span(1343, 1356), Span(271, 273), Span(273, 275), DateLayout.DayMonthYear, False))  # 4 it

    t.append(LocaleNames(Span(1356, 1445), Span(-1, -1), Span(1445, 1504), Span(132, 155), Span(1504, 1584), Span(1584, 1619), Span(1584, 1619), Span(1619, 1632), Span(271, 273), Span(273, 275), DateLayout.DeConnector, False))  # 5 pt

    t.append(LocaleNames(Span(1632, 1719), Span(-1, -1), Span(1719, 1766), Span(132, 155), Span(1766, 1824), Span(1824, 1844), Span(1824, 1844), Span(1844, 1857), Span(1857, 1861), Span(1861, 1865), DateLayout.DayMonthYear, False))  # 6 nl

    t.append(LocaleNames(Span(1865, 1967), Span(2172, 2272), Span(1967, 2015), Span(2015, 2038), Span(2038, 2099), Span(2099, 2133), Span(2133, 2158), Span(2158, 2172), Span(271, 273), Span(273, 275), DateLayout.CommaWeekdayDmy, False))  # 7 pl

    t.append(LocaleNames(Span(2272, 2419), Span(2724, 2875), Span(2419, 2519), Span(2519, 2554), Span(2554, 2670), Span(2670, 2704), Span(2670, 2704), Span(2704, 2724), Span(271, 273), Span(273, 275), DateLayout.CommaWeekdayDmy, False))  # 8 ru

    t.append(LocaleNames(Span(2875, 3052), Span(3363, 3524), Span(3052, 3161), Span(3161, 3196), Span(3196, 3301), Span(3301, 3335), Span(3301, 3335), Span(3335, 3355), Span(3355, 3359), Span(3359, 3363), DateLayout.CommaWeekdayDmy, False))  # 9 uk

    t.append(LocaleNames(Span(3524, 3615), Span(3799, 3892), Span(3615, 3671), Span(3671, 3697), Span(3697, 3753), Span(3753, 3776), Span(3753, 3776), Span(3776, 3791), Span(3791, 3795), Span(3795, 3799), DateLayout.DotDay, False))  # 10 cs

    t.append(LocaleNames(Span(3892, 3980), Span(4141, 4236), Span(3980, 4030), Span(4030, 4053), Span(4053, 4106), Span(4106, 4127), Span(4106, 4127), Span(4127, 4141), Span(271, 273), Span(273, 275), DateLayout.DotDay, False))  # 11 sk

    t.append(LocaleNames(Span(4236, 4332), Span(4519, 4619), Span(4332, 4381), Span(4381, 4419), Span(4419, 4477), Span(4477, 4505), Span(4477, 4505), Span(4505, 4519), Span(271, 273), Span(273, 275), DateLayout.DotDay, False))  # 12 hr

    t.append(LocaleNames(Span(4619, 4768), Span(-1, -1), Span(4768, 4851), Span(4851, 4886), Span(4886, 4982), Span(4982, 5030), Span(5030, 5064), Span(5064, 5084), Span(271, 273), Span(273, 275), DateLayout.DotDay, False))  # 13 sr

    t.append(LocaleNames(Span(5084, 5181), Span(-1, -1), Span(5181, 5240), Span(5240, 5263), Span(5263, 5315), Span(5315, 5349), Span(5349, 5377), Span(794, 807), Span(1857, 1861), Span(1861, 1865), DateLayout.CommaWeekdayDmy, False))  # 14 ro

    t.append(LocaleNames(Span(5377, 5482), Span(-1, -1), Span(5482, 5550), Span(5550, 5575), Span(5575, 5633), Span(5633, 5651), Span(5633, 5651), Span(5651, 5667), Span(5667, 5670), Span(5670, 5673), DateLayout.HuDot, True))  # 15 hu

    t.append(LocaleNames(Span(5673, 5779), Span(5977, 6107), Span(5779, 5849), Span(5849, 5872), Span(5872, 5938), Span(5938, 5958), Span(5938, 5958), Span(5958, 5971), Span(5971, 5974), Span(5974, 5977), DateLayout.DotDay, False))  # 16 fi

    t.append(LocaleNames(Span(6107, 6192), Span(-1, -1), Span(6192, 6250), Span(132, 155), Span(6250, 6302), Span(6302, 6333), Span(6333, 6356), Span(6356, 6369), Span(6369, 6371), Span(6371, 6373), DateLayout.DayMonthYear, False))  # 17 sv

    t.append(LocaleNames(Span(6373, 6455), Span(-1, -1), Span(6455, 6513), Span(132, 155), Span(6513, 6565), Span(6565, 6601), Span(6601, 6630), Span(6356, 6369), Span(1857, 1861), Span(1861, 1865), DateLayout.DotDay, False))  # 18 nb

    t.append(LocaleNames(Span(6630, 6713), Span(-1, -1), Span(6713, 6771), Span(132, 155), Span(6513, 6565), Span(6565, 6601), Span(6771, 6793), Span(6356, 6369), Span(271, 273), Span(273, 275), DateLayout.DotDay, False))  # 19 da

    t.append(LocaleNames(Span(6793, 7010), Span(7348, 7565), Span(7010, 7097), Span(7097, 7132), Span(7132, 7234), Span(7234, 7282), Span(7282, 7316), Span(7316, 7336), Span(7336, 7342), Span(7342, 7348), DateLayout.CommaWeekdayDmy, False))  # 20 el

    t.append(LocaleNames(Span(7565, 7645), Span(-1, -1), Span(7645, 7694), Span(7694, 7718), Span(7718, 7775), Span(7775, 7803), Span(7803, 7824), Span(7824, 7838), Span(7838, 7842), Span(7842, 7845), DateLayout.DayMonthYear, True))  # 21 tr

    t.append(LocaleNames(Span(7845, 7982), Span(-1, -1), Span(7845, 7982), Span(7982, 8017), Span(8017, 8113), Span(8017, 8113), Span(8113, 8181), Span(8181, 8201), Span(8201, 8203), Span(8203, 8205), DateLayout.CommaWeekdayDmy, False))  # 22 ar

    t.append(LocaleNames(Span(8205, 8336), Span(-1, -1), Span(8336, 8439), Span(3671, 3697), Span(8439, 8554), Span(8554, 8632), Span(8632, 8666), Span(8632, 8666), Span(8666, 8678), Span(8678, 8688), DateLayout.CommaWeekdayDmy, False))  # 23 he

    t.append(LocaleNames(Span(8688, 8882), Span(-1, -1), Span(8882, 9037), Span(9037, 9102), Span(9102, 9246), Span(9246, 9327), Span(9327, 9369), Span(9327, 9369), Span(9369, 9371), Span(9371, 9373), DateLayout.CommaWeekdayDmy, False))  # 24 hi

    t.append(LocaleNames(Span(9373, 9642), Span(-1, -1), Span(9642, 9758), Span(9642, 9758), Span(9758, 9947), Span(9947, 9987), Span(9947, 9987), Span(9987, 10020), Span(10020, 10050), Span(10050, 10080), DateLayout.DayMonthYear, False))  # 25 th

    t.append(LocaleNames(Span(10080, 10190), Span(-1, -1), Span(10190, 10264), Span(3671, 3697), Span(10264, 10339), Span(10339, 10371), Span(10371, 10391), Span(10371, 10391), Span(10391, 10393), Span(10393, 10395), DateLayout.CommaWeekdayDmy, False))  # 26 vi

    t.append(LocaleNames(Span(10395, 10481), Span(-1, -1), Span(10481, 10528), Span(132, 155), Span(10528, 10570), Span(10570, 10597), Span(10570, 10597), Span(10597, 10610), Span(271, 273), Span(273, 275), DateLayout.CommaWeekdayDmy, False))  # 27 id

    t.append(LocaleNames(Span(10610, 10691), Span(-1, -1), Span(10691, 10738), Span(10738, 10761), Span(10761, 10803), Span(10803, 10830), Span(10830, 10850), Span(10850, 10863), Span(10863, 10865), Span(10865, 10868), DateLayout.CommaWeekdayDmy, False))  # 28 ms

    t.append(LocaleNames(Span(10868, 10930), Span(-1, -1), Span(10868, 10930), Span(3671, 3697), Span(10930, 10999), Span(10999, 11026), Span(10999, 11026), Span(10999, 11026), Span(11026, 11032), Span(11032, 11038), DateLayout.JaCjk, True))  # 29 ja

    t.append(LocaleNames(Span(11038, 11100), Span(-1, -1), Span(11038, 11100), Span(11038, 11100), Span(11100, 11169), Span(11169, 11196), Span(11169, 11196), Span(11169, 11196), Span(11196, 11202), Span(11202, 11208), DateLayout.KoCjk, True))  # 30 ko

    t.append(LocaleNames(Span(11208, 11297), Span(-1, -1), Span(10868, 10930), Span(3671, 3697), Span(11297, 11366), Span(11366, 11414), Span(11414, 11441), Span(11414, 11441), Span(11441, 11447), Span(11447, 11453), DateLayout.ZhCjk, True))  # 31 zh

    t.append(LocaleNames(Span(10868, 10930), Span(-1, -1), Span(10868, 10930), Span(3671, 3697), Span(11297, 11366), Span(11453, 11501), Span(11414, 11441), Span(11414, 11441), Span(11441, 11447), Span(11447, 11453), DateLayout.ZhCjk, True))  # 32 zh-Hant

    t.append(LocaleNames(Span(11501, 11583), Span(11785, 11906), Span(11583, 11643), Span(11643, 11679), Span(11679, 11738), Span(11738, 11765), Span(11738, 11765), Span(11765, 11785), Span(1082, 1087), Span(1087, 1092), DateLayout.CommaWeekdayDmy, False))  # 33 ca

    t.append(LocaleNames(Span(11906, 12057), Span(-1, -1), Span(12057, 12142), Span(12142, 12177), Span(12177, 12279), Span(3301, 3335), Span(3301, 3335), Span(12279, 12299), Span(12299, 12309), Span(12309, 12319), DateLayout.CommaWeekdayDmy, False))  # 34 bg

    t.append(LocaleNames(Span(12319, 12419), Span(12675, 12781), Span(12419, 12489), Span(12489, 12512), Span(12512, 12603), Span(12603, 12624), Span(12624, 12645), Span(12645, 12659), Span(12659, 12669), Span(12669, 12675), DateLayout.LtYear, False))  # 35 lt

    return t^


def pipe_nth(packed: String, idx: Int) -> String:
    """Returns the `idx`-th `|`-delimited segment of `packed`, or "" when out of range."""
    if idx < 0:
        return String("")
    var i = 0
    for part in packed.split("|"):
        if i == idx:
            return String(part)
        i += 1
    return String("")


def split_12(packed: String) -> List[String]:
    var out = List[String]()
    for part in packed.split("|"):
        out.append(String(part))
    return out^


def split_7(packed: String) -> List[String]:
    return split_12(packed)


def _is_alpha(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def _is_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


def _is_ascii(s: String) -> Bool:
    for b in s.as_bytes():
        if b >= 128:
            return False
    return True


def _from_ascii_lower(raw: String) -> String:
    """Lowercase ASCII subtag, or "" when longer than 8 bytes or non-ASCII (the upstream INVALID)."""
    if raw.byte_length() > 8 or not _is_ascii(raw):
        return String("")
    return raw.lower()


def _is_ws(b: UInt8) -> Bool:
    return b == 32 or (b >= 9 and b <= 13)


def _trim_ascii(s: String) -> String:
    var bytes = s.as_bytes()
    var lo = 0
    var hi = len(bytes)
    while lo < hi and _is_ws(bytes[lo]):
        lo += 1
    while hi > lo and _is_ws(bytes[hi - 1]):
        hi -= 1
    return String(s[byte=lo:hi])


def _split_any(s: String, seps: String) -> List[String]:
    """Splits on any byte in `seps`, dropping empty pieces (the upstream `split(..).filter(nonempty)`)."""
    var out = List[String]()
    var sep_bytes = seps.as_bytes()
    var bytes = s.as_bytes()
    var start = 0
    for i in range(len(bytes) + 1):
        var is_sep = i == len(bytes)
        if not is_sep:
            for sb in sep_bytes:
                if sb == bytes[i]:
                    is_sep = True
        if is_sep:
            if i > start:
                out.append(String(s[byte=start:i]))
            start = i + 1
    return out^


@fieldwise_init
struct NormSubtags(Copyable, ImplicitlyCopyable):
    """Normalized (language, script, region) subtags. Empty string means absent (or invalid language)."""

    var lang: String
    var script: String
    var region: String


def normalize_parts(tag: String) -> NormSubtags:
    var trimmed = _trim_ascii(tag)
    var cut = trimmed.byte_length()
    var tb = trimmed.as_bytes()
    for i in range(len(tb)):
        if tb[i] == 46 or tb[i] == 64:  # '.' or '@'
            cut = i
            break
    var head = String(trimmed[byte=0:cut])
    var parts = _split_any(head, "-_")
    var lang = String("en")
    if len(parts) > 0:
        lang = _from_ascii_lower(parts[0])
    var script = String("")
    var region = String("")
    var n = len(parts)
    for k in range(1, n):
        var part = parts[k]
        var pb = part.as_bytes()
        if len(pb) == 1:
            break
        var all_alpha = True
        var all_digit = True
        for b in pb:
            if not _is_alpha(b):
                all_alpha = False
            if not _is_digit(b):
                all_digit = False
        if script.byte_length() == 0 and region.byte_length() == 0 and len(pb) == 4 and all_alpha:
            script = _from_ascii_lower(part)
        elif region.byte_length() == 0 and ((len(pb) == 2 and all_alpha) or (len(pb) == 3 and all_digit)):
            region = _from_ascii_lower(part)
    return NormSubtags(lang, script, region)


@fieldwise_init
struct Lookup(Copyable, ImplicitlyCopyable):
    var id: Int
    var layout: DateLayout


def lookup(tag: String) -> Lookup:
    var norm = normalize_parts(tag)
    var lang = norm.lang
    var script = norm.script
    var region = norm.region

    if lang == "zh":
        var hant = script == "hant" or region == "tw" or region == "hk" or region == "mo"
        var id = LOC_ZH_HANT if hant else LOC_ZH
        return Lookup(id, locales()[id].layout)

    if lang == "en":
        var gb = (
            region == "001" or region == "150" or region == "gb" or region == "au" or region == "nz"
            or region == "ie" or region == "in" or region == "sg" or region == "za" or region == "hk"
            or region == "ke" or region == "ng"
        )
        return Lookup(LOC_EN, DateLayout.EnGb if gb else DateLayout.EnUs)

    var id = LOC_EN
    if lang == "de":
        id = LOC_DE
    elif lang == "fr":
        id = LOC_FR
    elif lang == "es":
        id = LOC_ES
    elif lang == "it":
        id = LOC_IT
    elif lang == "pt":
        id = LOC_PT
    elif lang == "nl":
        id = LOC_NL
    elif lang == "pl":
        id = LOC_PL
    elif lang == "ru":
        id = LOC_RU
    elif lang == "uk":
        id = LOC_UK
    elif lang == "cs":
        id = LOC_CS
    elif lang == "sk":
        id = LOC_SK
    elif lang == "hr":
        id = LOC_HR
    elif lang == "sr":
        id = LOC_SR
    elif lang == "ro":
        id = LOC_RO
    elif lang == "hu":
        id = LOC_HU
    elif lang == "fi":
        id = LOC_FI
    elif lang == "sv":
        id = LOC_SV
    elif lang == "nb" or lang == "nn" or lang == "no":
        id = LOC_NB
    elif lang == "da":
        id = LOC_DA
    elif lang == "el":
        id = LOC_EL
    elif lang == "tr":
        id = LOC_TR
    elif lang == "ar":
        id = LOC_AR
    elif lang == "he" or lang == "iw":
        id = LOC_HE
    elif lang == "hi":
        id = LOC_HI
    elif lang == "th":
        id = LOC_TH
    elif lang == "vi":
        id = LOC_VI
    elif lang == "id" or lang == "in":
        id = LOC_ID
    elif lang == "ms":
        id = LOC_MS
    elif lang == "ja":
        id = LOC_JA
    elif lang == "ko":
        id = LOC_KO
    elif lang == "ca":
        id = LOC_CA
    elif lang == "bg":
        id = LOC_BG
    elif lang == "lt":
        id = LOC_LT
    return Lookup(id, locales()[id].layout)
