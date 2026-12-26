import SwiftUI
import UIKit

struct SequencePanel: View {
    let model: ProbeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("两步结果：0 到 7 再到 77").font(.headline)
            Text("序列：\(model.sequence.status)").font(.callout)
            if let reason = model.sequence.stopReason {
                Text("已停止：\(reason)").foregroundStyle(.orange)
            }
            Text("两次固定点按，均确认送达，中间获取新画面。由你验证数字；不使用 OCR 或参考匹配。").font(.caption)
            ForEach(model.sequence.actions, id: \.step) { action in
                HStack {
                    Image(systemName: action.commandAccepted ? "checkmark.circle.fill" : "circle")
                    Text("点按 \(action.step)：\(action.commandAccepted ? "已接受" : action.commandAttempted ? "已尝试" : "未尝试")")
                    if let seconds = action.commandBackgroundSeconds {
                        Text("\(seconds, specifier: "%.2f") 秒").monospacedDigit()
                    }
                }.font(.callout)
            }
            if let intermediate = model.sequenceIntermediate {
                Text("两次点按之间的截图——确认出现 7").font(.subheadline.bold())
                Image(uiImage: UIImage(cgImage: intermediate.image))
                    .resizable().scaledToFit().frame(maxHeight: 240).privacySensitive()
            }
            if let result = model.sequenceResult {
                Text("第二次点按后——确认出现 77").font(.subheadline.bold())
                Image(uiImage: UIImage(cgImage: result.image))
                    .resizable().scaledToFit().frame(maxHeight: 300).privacySensitive()
                Button("我看到了 0，然后是 7，最后是 77", action: model.confirmSequenceResult)
                    .buttonStyle(.borderedProminent)
                Text(model.sequence.userConfirmedZeroSevenSeventySeven
                     ? "你的确认已记录。请发送「查看报告」。"
                     : "仅当该序列确实发生时才确认。图像变化本身不能证明 77。")
                    .font(.caption)
            }
        }
    }
}
