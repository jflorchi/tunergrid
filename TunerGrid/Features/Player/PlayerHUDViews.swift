import UIKit

final class TunerGridLoadingView: UIView {
    private let gridLayer = CALayer()
    private let sweepLayer = CALayer()
    private var cellLayers: [CALayer] = []
    private var isAnimating = false

    override init(frame: CGRect) {
        super.init(frame: frame)

        isHidden = true
        alpha = 0
        backgroundColor = TV.bgUIColor
        layer.cornerRadius = 18
        layer.masksToBounds = true

        gridLayer.masksToBounds = true
        layer.addSublayer(gridLayer)

        sweepLayer.backgroundColor = TV.accentUIColor.withAlphaComponent(0.95).cgColor
        sweepLayer.shadowColor = TV.accentUIColor.cgColor
        sweepLayer.shadowOpacity = 0.75
        sweepLayer.shadowRadius = 8
        sweepLayer.shadowOffset = .zero
        gridLayer.addSublayer(sweepLayer)

        for _ in 0..<9 {
            let cell = CALayer()
            cell.cornerRadius = 3
            cell.backgroundColor = TV.accentUIColor.withAlphaComponent(0.18).cgColor
            gridLayer.addSublayer(cell)
            cellLayers.append(cell)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()

        let gridSize: CGFloat = 88
        gridLayer.frame = CGRect(
            x: (bounds.width - gridSize) / 2,
            y: (bounds.height - gridSize) / 2,
            width: gridSize,
            height: gridSize
        )

        let gap: CGFloat = 8
        let cellSize = (gridSize - gap * 2) / 3
        for (index, cell) in cellLayers.enumerated() {
            let row = index / 3
            let column = index % 3
            cell.frame = CGRect(
                x: CGFloat(column) * (cellSize + gap),
                y: CGFloat(row) * (cellSize + gap),
                width: cellSize,
                height: cellSize
            )
            cell.cornerRadius = 4
        }

        sweepLayer.frame = CGRect(x: -10, y: 0, width: 5, height: gridSize)
        if isAnimating {
            startSweepAnimation()
        }
    }

    func startAnimating() {
        guard !isAnimating else { return }
        isAnimating = true
        isHidden = false
        layer.removeAllAnimations()
        UIView.animate(withDuration: 0.16) { self.alpha = 1 }

        for (index, cell) in cellLayers.enumerated() {
            let pulse = CAKeyframeAnimation(keyPath: "opacity")
            pulse.values = [0.18, 0.95, 0.32, 0.18]
            pulse.keyTimes = [0, 0.35, 0.7, 1]
            pulse.duration = 1.15
            pulse.beginTime = CACurrentMediaTime() + Double(index) * 0.055
            pulse.repeatCount = .infinity
            pulse.timingFunctions = [
                CAMediaTimingFunction(name: .easeInEaseOut),
                CAMediaTimingFunction(name: .easeOut),
                CAMediaTimingFunction(name: .easeInEaseOut),
            ]
            cell.add(pulse, forKey: "tunergrid.cellPulse")
        }

        startSweepAnimation()
    }

    func stopAnimating() {
        guard isAnimating || !isHidden else { return }
        isAnimating = false
        cellLayers.forEach { $0.removeAnimation(forKey: "tunergrid.cellPulse") }
        sweepLayer.removeAnimation(forKey: "tunergrid.sweep")

        UIView.animate(withDuration: 0.18, animations: {
            self.alpha = 0
        }, completion: { _ in
            if !self.isAnimating {
                self.isHidden = true
            }
        })
    }

    private func startSweepAnimation() {
        sweepLayer.removeAnimation(forKey: "tunergrid.sweep")

        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = -8
        sweep.toValue = gridLayer.bounds.width + 8
        sweep.duration = 0.9
        sweep.beginTime = CACurrentMediaTime() + 0.12
        sweep.repeatCount = .infinity
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sweepLayer.add(sweep, forKey: "tunergrid.sweep")
    }
}

final class ChannelHUDView: UIView {
    private let numberLabel = UILabel()
    private let nameLabel = UILabel()
    private var hideTimer: Timer?

    override init(frame: CGRect) {
        super.init(frame: frame)

        backgroundColor = TV.bgUIColor
        layer.cornerRadius = 16
        layer.masksToBounds = true

        numberLabel.font = .systemFont(ofSize: 48, weight: .heavy)
        numberLabel.textColor = TV.accentUIColor
        numberLabel.textAlignment = .center
        numberLabel.setContentHuggingPriority(.required, for: .horizontal)

        nameLabel.font = .systemFont(ofSize: 30, weight: .semibold)
        nameLabel.textColor = TV.inkUIColor
        nameLabel.numberOfLines = 1

        let divider = UIView()
        divider.backgroundColor = TV.accentUIColor
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.widthAnchor.constraint(equalToConstant: 2).isActive = true

        let stack = UIStackView(arrangedSubviews: [numberLabel, divider, nameLabel])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 22),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -22),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -32),
            divider.heightAnchor.constraint(equalTo: stack.heightAnchor, multiplier: 0.55),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        hideTimer?.invalidate()
    }

    func show(channel: Channel) {
        if let number = channel.channelNumber {
            numberLabel.text = "CH \(ChannelFormatting.numberLabel(number))"
            numberLabel.isHidden = false
        } else {
            numberLabel.isHidden = true
        }
        nameLabel.text = channel.name
        showTemporarily(for: 3.0, fadeDuration: 0.35)
    }

    private func showTemporarily(for interval: TimeInterval, fadeDuration: TimeInterval) {
        hideTimer?.invalidate()
        layer.removeAllAnimations()
        alpha = 0
        UIView.animate(withDuration: 0.18) { self.alpha = 1 }
        hideTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                UIView.animate(withDuration: fadeDuration) { self?.alpha = 0 }
            }
        }
    }
}

final class StreamInfoHUDView: UIView {
    private let resLabel = UILabel()
    private let fpsLabel = UILabel()
    private var hideTimer: Timer?

    override init(frame: CGRect) {
        super.init(frame: frame)

        backgroundColor = TV.bgUIColor
        layer.cornerRadius = 12
        layer.masksToBounds = true

        resLabel.font = .systemFont(ofSize: 34, weight: .bold)
        resLabel.textColor = TV.accentUIColor
        resLabel.textAlignment = .center

        fpsLabel.font = .systemFont(ofSize: 20, weight: .medium)
        fpsLabel.textColor = TV.mutedInkUIColor
        fpsLabel.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [resLabel, fpsLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -22),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        hideTimer?.invalidate()
    }

    func show(resolution: String, fps: String?) {
        resLabel.text = resolution
        fpsLabel.text = fps
        fpsLabel.isHidden = fps == nil

        hideTimer?.invalidate()
        layer.removeAllAnimations()
        alpha = 0
        UIView.animate(withDuration: 0.18) { self.alpha = 1 }
        hideTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                UIView.animate(withDuration: 0.4) { self?.alpha = 0 }
            }
        }
    }
}
