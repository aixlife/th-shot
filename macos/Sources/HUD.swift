import AppKit

/// 화면 하단에 잠깐 떴다 사라지는 알림.
enum HUD {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?

    static func show(_ title: String, detail: String? = nil) {
        hideWork?.cancel()
        panel?.orderOut(nil)

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = .labelColor
        let stack = NSStackView(views: [titleLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        if let detail, !detail.isEmpty {
            let d = NSTextField(labelWithString: detail)
            d.font = .systemFont(ofSize: 12)
            d.textColor = .secondaryLabelColor
            d.lineBreakMode = .byTruncatingTail
            d.maximumNumberOfLines = 3
            d.preferredMaxLayoutWidth = 360
            stack.addArrangedSubview(d)
        }

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: effect.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -12),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
        ])
        let size = effect.fittingSize

        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = effect
        // 캡처를 끝낸 자리(마우스 포인터)가 있는 모니터에, 포인터 바로 아래에 띄운다.
        // 외부 모니터에서 캡처해도 시선을 맥 화면으로 옮기지 않게 한다.
        let mouse = NSEvent.mouseLocation
        let screens = NSScreen.screens
        if let index = screens.firstIndex(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? (screens.isEmpty ? nil : 0) {
            let f = screens[index].visibleFrame
            var x = mouse.x - size.width / 2
            var y = mouse.y - 28 - size.height              // 포인터 아래
            if y < f.minY + 8 { y = mouse.y + 28 }           // 아래 공간이 없으면 위
            x = min(max(x, f.minX + 8), f.maxX - size.width - 8)
            y = min(max(y, f.minY + 8), f.maxY - size.height - 8)
            p.setFrameOrigin(NSPoint(x: x, y: y))
            Log.write("알림 위치: 화면 \(index + 1)/\(screens.count)")
        }
        p.alphaValue = 1
        p.orderFrontRegardless()
        panel = p

        let work = DispatchWorkItem {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; p.animator().alphaValue = 0 },
                                                 completionHandler: { p.orderOut(nil) })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }
}
