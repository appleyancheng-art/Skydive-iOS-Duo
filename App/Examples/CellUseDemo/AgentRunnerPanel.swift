import SwiftUI
import UIKit

struct AgentRunnerPanel: View {
    let run: OnDeviceAgentRun
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("智能体运行器：\(run.demo)").font(.headline)
            Text("状态：\(run.report.runner.status.rawValue)")
            Text("执行模式：\(run.report.executionMode) · 首次决策在 \(run.report.minimumBackgroundSeconds, specifier: "%.0f") 秒后")
                .font(.caption)
            Text("提供的画面：\(run.report.runner.observations.count) · 已接受输入：\(run.report.runner.acceptedInputCount) · 等待：\(run.report.runner.waitCount)")
                .font(.caption)
            if let reason = run.report.runner.stopReason { Text("已停止：\(reason)").foregroundStyle(.orange) }
            Text("脚本客户端用于演练运行时。请自行查看结果；它不会解读截图。")
                .font(.caption)
            if run.demo == "calculator", let image = run.intermediateImage {
                Text("第一次点按后——确认出现 7")
                Image(uiImage: UIImage(cgImage: image.image))
                    .resizable().scaledToFit().frame(maxHeight: 240).privacySensitive()
            }
            if let image = run.finalImage {
                Text(run.demo == "calculator" ? "第二次点按后——确认出现 77" : "输入后——查看结果画面")
                Image(uiImage: UIImage(cgImage: image.image))
                    .resizable().scaledToFit().frame(maxHeight: 240).privacySensitive()
                if run.demo == "calculator" {
                    Button("我看到了 0，然后是 7，最后是 77", action: run.confirmDemoResult)
                        .buttonStyle(.borderedProminent).disabled(run.report.runner.status != .completed)
                } else {
                    Button(run.demo == "swipe" ? "设置列表已滚动" : "草稿中包含确切的测试文本", action: run.confirmControlResult)
                        .buttonStyle(.borderedProminent).disabled(run.report.runner.status != .completed)
                }
            }
            if run.report.userConfirmedZeroSevenSeventySeven || run.report.userConfirmedControlResult { Text("你的确认已记录。请发送「查看报告」。").font(.caption) }
        }
    }
}
