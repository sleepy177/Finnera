import Foundation

enum Look: String, CaseIterable, Codable {
    case natural = "原色", ccd = "CCD", film = "胶片", cool = "冷白", warm = "暖调", mono = "黑白", soft = "柔光", cinema = "电影", negative = "彩负", portrait = "自然人像", vintage = "褪色", street = "街拍"
    case stock1 = "琥珀100", stock2 = "暖金200", stock3 = "柔彩400", stock4 = "鲜彩100", stock5 = "日光200", stock6 = "暮色400", stock7 = "青影800", stock8 = "银盐100", stock9 = "银盐400", stock10 = "反转50", stock11 = "千禧蓝", stock12 = "千禧粉", stock13 = "闪光白", stock14 = "冷青数码", stock15 = "暖黄数码", stock16 = "低感数码", stock17 = "高感数码", stock18 = "旧日数码", stock19 = "奶油肤色", stock20 = "清透肤色", stock21 = "暖阳人像", stock22 = "冷调人像", stock23 = "柔雾人像", stock24 = "自然肤色", stock25 = "钨光500", stock26 = "蓝橙电影", stock27 = "低调电影", stock28 = "日光电影", stock29 = "夜幕电影", stock30 = "银幕黑白", stock31 = "复古银幕", stock32 = "暮光电影", stock33 = "森林", stock34 = "海岸", stock35 = "雪原", stock36 = "沙漠", stock37 = "晨光", stock38 = "晚霞"
    var stockBase: Look? {
        switch self {
        case .stock1, .stock2, .stock3, .stock4, .stock5, .stock6, .stock7, .stock8, .stock9, .stock10: return .film
        case .stock11, .stock12, .stock13, .stock14, .stock15, .stock16, .stock17, .stock18: return .ccd
        case .stock19, .stock20, .stock21, .stock22, .stock23, .stock24: return .portrait
        case .stock25, .stock26, .stock27, .stock28, .stock29, .stock30, .stock31, .stock32: return .cinema
        case .stock33, .stock34, .stock35, .stock36, .stock37, .stock38: return .natural
        default: return nil
        }
    }
    var stockIndex: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    var category: String {
        switch self {
        case .stock1, .stock2, .stock3, .stock4, .stock5, .stock6, .stock7, .stock8, .stock9, .stock10: return "胶片"
        case .stock11, .stock12, .stock13, .stock14, .stock15, .stock16, .stock17, .stock18: return "数码"
        case .stock19, .stock20, .stock21, .stock22, .stock23, .stock24: return "人像"
        case .stock25, .stock26, .stock27, .stock28, .stock29, .stock30, .stock31, .stock32: return "电影"
        case .stock33, .stock34, .stock35, .stock36, .stock37, .stock38: return "风景"
        case .film, .negative, .vintage, .mono: return "胶片"
        case .natural, .ccd, .cool, .warm: return "数码"
        case .portrait, .soft: return "人像"
        case .cinema, .street: return "电影"
        }
    }
}
