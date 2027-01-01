import SwiftUI

enum ShootingLesson: Int, CaseIterable {
    case camera, lens, focus, styles, manual, movie, review, board

    var title: LocalizedStringKey {
        switch self {
        case .camera: return "第一张照片"
        case .lens: return "改变取景范围"
        case .focus: return "对焦与曝光"
        case .styles: return "试一卷胶片"
        case .manual: return "需要精确控制时"
        case .movie: return "录制视频"
        case .review: return "重新调色"
        case .board: return "把照片放进手帐"
        }
    }
    var detail: LocalizedStringKey {
        switch self {
        case .camera: return "轻点白色快门拍照。缩略图会打开刚拍的原片和成片。"
        case .lens: return "用双指连续变焦，轻点倍率快速切换。打开刻度盘可精调，点翻转切换前后镜头。"
        case .focus: return "点取景画面对焦，竖滑调整曝光。长按锁定对焦和曝光，再点一次解除。"
        case .styles: return "点风格图标，选择同一画面的不同配色。点滑杆调整影调、色彩和强度。"
        case .manual: return "点专业参数，选 ISO、快门、白平衡或对焦，拖动刻度。点自动恢复。"
        case .movie: return "切换到录像，点红色按钮开始，再点停止。需要声音时才会请求麦克风权限。"
        case .review: return "轻点缩略图，选择编辑。拖动刻度，双击复位，按住照片比较。原片会单独保留。"
        case .board: return "点手帐直接开始创作。单指移动对象或写字，双指移动和缩放画布。"
        }
    }
    var next: Self? { Self(rawValue: rawValue + 1) }
}

struct GuideBanner: View {
    let step: ShootingLesson
    var finish: () -> Void
    var next: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text("\(step.rawValue + 1)/\(ShootingLesson.allCases.count)").studioReadout().foregroundStyle(.secondary)
                Text(step.title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                if step.next != nil { Button("跳过", action: finish).frame(minWidth: 44, minHeight: 44) }
                Button(step.next == nil ? "完成" : "下一项", action: next)
                    .frame(minWidth: 44, minHeight: 44).foregroundStyle(StudioColor.active)
            }.font(.caption)
            Text(step.detail).font(.footnote).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12).padding(.bottom, 12)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
    }
}

struct CameraWelcome: View {
    var start: (_ guided: Bool) -> Void
    var library: () -> Void
    var board: () -> Void
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: "viewfinder").font(.system(size: 42, weight: .light))
                    .foregroundStyle(StudioColor.active).accessibilityHidden(true)
                Text("Finnera").font(.largeTitle.weight(.semibold))
                Text("允许使用相机后即可取景和拍摄。照片和剪辑先保存在设备内，你可以随时决定是否存入系统相册。")
                    .font(.body).foregroundStyle(.secondary)
                Button { start(true) } label: {
                    Text("打开取景，跟随引导").frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(.white).foregroundStyle(.black)
                Button("跳过教程，直接拍摄") { start(false) }.frame(maxWidth: .infinity, minHeight: 44)
                HStack {
                    Button("相册", action: library).frame(minWidth: 44, minHeight: 44)
                    Spacer()
                    Button("手帐", action: board).frame(minWidth: 44, minHeight: 44)
                }.foregroundStyle(.secondary)
            }
            .frame(maxWidth: 380).padding(28).frame(maxWidth: .infinity)
        }
        .modifier(SoftCameraEdges()).scrollBounceBehavior(.basedOnSize).defaultScrollAnchor(.center)
        .background(StudioColor.backdrop.ignoresSafeArea())
    }
}
