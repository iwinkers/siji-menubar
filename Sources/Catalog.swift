import SwiftUI
import AppKit

enum Season: String {
    case spring = "春"
    case summer = "夏"
    case autumn = "秋"
    case winter = "冬"

    var accent: Color {
        switch self {
        case .spring: return Color(red: 0.30, green: 0.58, blue: 0.40)
        case .summer: return Color(red: 0.80, green: 0.38, blue: 0.25)
        case .autumn: return Color(red: 0.72, green: 0.53, blue: 0.22)
        case .winter: return Color(red: 0.31, green: 0.47, blue: 0.70)
        }
    }

    var symbol: String {
        switch self {
        case .spring: return "leaf"
        case .summer: return "sun.max"
        case .autumn: return "wind"
        case .winter: return "snowflake"
        }
    }
}

struct TermInfo {
    let name: String
    let season: Season
    let longitude: Int
    let meaning: String
    let hou: [String]
    let custom: String
}

enum Catalog {
    /// 按公历时间先后排列：小寒 … 冬至（与 SolarTermData 的时刻顺序一一对应）
    static let all: [TermInfo] = [
        TermInfo(name: "小寒", season: .winter, longitude: 285,
                 meaning: "冷气积久而寒，但还没有冷到极点。北方常有“小寒胜大寒”的说法，一年中最冷的日子往往从此开始。",
                 hou: ["雁北乡", "鹊始巢", "雉始雊"],
                 custom: "吃腊八粥、腌腊味、准备年货"),
        TermInfo(name: "大寒", season: .winter, longitude: 300,
                 meaning: "一年中最冷的时段，也是二十四节气的最后一个。过了大寒又是立春，寒气里已藏着新一轮的开始。",
                 hou: ["鸡始乳", "征鸟厉疾", "水泽腹坚"],
                 custom: "除尘扫屋、做腊味、备年货迎年"),
        TermInfo(name: "立春", season: .spring, longitude: 315,
                 meaning: "二十四节气之首，东风送暖、大地解冻，一年的春天从这一天开始。古人把这天当作岁首来庆贺。",
                 hou: ["东风解冻", "蛰虫始振", "鱼陟负冰"],
                 custom: "咬春吃春饼、打春牛、贴“宜春”字"),
        TermInfo(name: "雨水", season: .spring, longitude: 330,
                 meaning: "降水开始增多，雪渐少、雨渐多。草木在湿润的空气里萌动，春意正式铺开。",
                 hou: ["獭祭鱼", "候雁北", "草木萌动"],
                 custom: "回娘家送罐罐肉、占稻色看年成"),
        TermInfo(name: "惊蛰", season: .spring, longitude: 345,
                 meaning: "春雷乍动，惊醒蛰伏一冬的虫豸，天气回暖、雨水增多，春耕由此忙起来。",
                 hou: ["桃始华", "仓庚鸣", "鹰化为鸠"],
                 custom: "吃梨润燥、蒙鼓皮、祭白虎"),
        TermInfo(name: "春分", season: .spring, longitude: 0,
                 meaning: "太阳直射赤道，昼夜几乎等长，春季过半。此日之后北半球白昼一天天长起来。",
                 hou: ["玄鸟至", "雷乃发声", "始电"],
                 custom: "竖蛋、吃春菜、放风筝、祭日"),
        TermInfo(name: "清明", season: .spring, longitude: 15,
                 meaning: "天气清朗、草木繁茂，既是节气也是节日。气清景明之时，人们扫墓追远，也踏青赏春。",
                 hou: ["桐始华", "田鼠化为鴽", "虹始见"],
                 custom: "扫墓祭祖、踏青插柳、吃青团"),
        TermInfo(name: "谷雨", season: .spring, longitude: 30,
                 meaning: "雨生百谷，是春季最后一个节气。此时雨水充足、气温升高，播种移苗、种瓜点豆正当时。",
                 hou: ["萍始生", "鸣鸠拂其羽", "戴胜降于桑"],
                 custom: "喝谷雨茶、赏牡丹、祭仓颉"),
        TermInfo(name: "立夏", season: .summer, longitude: 45,
                 meaning: "夏季开始，气温明显升高、雷雨增多，万物进入旺盛生长期。",
                 hou: ["蝼蝈鸣", "蚯蚓出", "王瓜生"],
                 custom: "称人、斗蛋、尝三新"),
        TermInfo(name: "小满", season: .summer, longitude: 60,
                 meaning: "夏熟作物的籽粒开始灌浆饱满，但还没有成熟，故称“小满”。雨水渐盛，江河渐满。",
                 hou: ["苦菜秀", "靡草死", "麦秋至"],
                 custom: "祭车神、吃苦菜、抢水"),
        TermInfo(name: "芒种", season: .summer, longitude: 75,
                 meaning: "有芒的麦子要抢收，有芒的稻子要抢种，“芒种”谐音“忙种”，是一年中农事最忙的时节。",
                 hou: ["螳螂生", "鵙始鸣", "反舌无声"],
                 custom: "送花神、煮青梅、安苗"),
        TermInfo(name: "夏至", season: .summer, longitude: 90,
                 meaning: "太阳直射北回归线，北半球白昼最长、影子最短。此后昼渐短、夜渐长，暑热却才刚起步。",
                 hou: ["鹿角解", "蜩始鸣", "半夏生"],
                 custom: "吃夏至面、消暑纳凉、祭祖"),
        TermInfo(name: "小暑", season: .summer, longitude: 105,
                 meaning: "天气开始炎热，但还不是最热的时候。出梅入伏，雷雨、台风渐渐多起来。",
                 hou: ["温风至", "蟋蟀居壁", "鹰始击"],
                 custom: "食新尝米、晒书晒衣、吃三宝"),
        TermInfo(name: "大暑", season: .summer, longitude: 120,
                 meaning: "一年中最炎热的时段，湿热蒸腾、雷雨频繁，也是农作物生长最快的时期。",
                 hou: ["腐草为萤", "土润溽暑", "大雨时行"],
                 custom: "饮伏茶、吃仙草、送大暑船"),
        TermInfo(name: "立秋", season: .autumn, longitude: 135,
                 meaning: "秋季开始，暑气还未散尽，但凉风已至、早晚渐有凉意，梧桐开始落叶。",
                 hou: ["凉风至", "白露降", "寒蝉鸣"],
                 custom: "贴秋膘、啃秋、晒秋"),
        TermInfo(name: "处暑", season: .autumn, longitude: 150,
                 meaning: "“处”是终止的意思，暑气至此而止。早晚转凉，秋高气爽的日子开始多起来。",
                 hou: ["鹰乃祭鸟", "天地始肃", "禾乃登"],
                 custom: "吃鸭子、放河灯、开渔节"),
        TermInfo(name: "白露", season: .autumn, longitude: 165,
                 meaning: "天气转凉，夜里水汽在草木上凝成白色露珠。古人以四时配五行，秋属金、金色白，故称白露。",
                 hou: ["鸿雁来", "玄鸟归", "群鸟养羞"],
                 custom: "收清露、饮白露茶、吃龙眼"),
        TermInfo(name: "秋分", season: .autumn, longitude: 180,
                 meaning: "太阳再次直射赤道，昼夜平分、秋季过半。自 2018 年起，这天也是“中国农民丰收节”。",
                 hou: ["雷始收声", "蛰虫坯户", "水始涸"],
                 custom: "祭月、吃秋菜、竖蛋、送秋牛"),
        TermInfo(name: "寒露", season: .autumn, longitude: 195,
                 meaning: "露气寒凉，将要凝结成霜，是秋季第一个带“寒”字的节气。北方已入深秋，菊黄蟹肥。",
                 hou: ["鸿雁来宾", "雀入大水为蛤", "菊有黄华"],
                 custom: "赏菊、登高、吃芝麻、饮秋茶"),
        TermInfo(name: "霜降", season: .autumn, longitude: 210,
                 meaning: "天气渐冷、开始降霜，是秋季最后一个节气。霜降并不表示“降霜”，而是气温骤降、昼夜温差大。",
                 hou: ["豺乃祭兽", "草木黄落", "蛰虫咸俯"],
                 custom: "吃柿子、赏红叶、进补"),
        TermInfo(name: "立冬", season: .winter, longitude: 225,
                 meaning: "冬季开始，万物收藏、规避寒冷。北方不少地方在这天吃饺子，取“交子之时”的意思。",
                 hou: ["水始冰", "地始冻", "雉入大水为蜃"],
                 custom: "吃饺子、补冬、祭祖饮宴"),
        TermInfo(name: "小雪", season: .winter, longitude: 240,
                 meaning: "开始降雪，但雪量还不大，故称小雪。气温降到零度以下，寒潮与大风逐渐频繁。",
                 hou: ["虹藏不见", "天气上升地气下降", "闭塞而成冬"],
                 custom: "腌腊肉、晒鱼干、吃糍粑"),
        TermInfo(name: "大雪", season: .winter, longitude: 255,
                 meaning: "降雪的可能与雪量都增大，天寒地冻。“大雪”是气候概念，指这一时期气温显著下降、降水增多。",
                 hou: ["鹖鴠不鸣", "虎始交", "荔挺出"],
                 custom: "腌肉、观赏封河、进补"),
        TermInfo(name: "冬至", season: .winter, longitude: 270,
                 meaning: "太阳直射南回归线，北半球白昼最短、影子最长。自此“数九”开始，阴极阳生，故有“冬至大如年”。",
                 hou: ["蚯蚓结", "麋角解", "水泉动"],
                 custom: "北方吃饺子、南方吃汤圆、祭祖")
    ]

    /// 按四季顺序排列：立春起，每季 6 个节气
    static let seasonalOrder: [Int] = {
        let indices = Array(all.indices)
        guard let start = all.firstIndex(where: { $0.name == "立春" }) else { return indices }
        return Array(indices.dropFirst(start)) + Array(indices.prefix(start))
    }()

    /// 本季第几个节气
    static func seasonalOrdinal(of info: TermInfo) -> Int {
        let sameSeason = seasonalOrder.filter { all[$0].season == info.season }
        guard let pos = sameSeason.firstIndex(where: { all[$0].name == info.name }) else { return 1 }
        return pos + 1
    }
}
