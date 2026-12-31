import FlaccyCore
import MidgarStage
import UIKit

/// The first screen: what Flaccy is on a TV, in one line, and the two ways to hear something within a minute.
final class TVWelcomeViewController: UIViewController {

    private let hero = MidgarHeroView(look: PaywallHeroStage.look(palette: TVColor.brand, followsCovers: false))
    private lazy var connect = TVButton(TVServerCopy.connect, symbol: "server.rack", style: .prominent) { [weak self] in
        self?.navigationController?.pushViewController(TVConnectViewController(), animated: true)
    }
    private lazy var sample = TVButton(HomeCopy.playSampleAlbum, symbol: "play.fill") { TVSample.start() }
    private lazy var guide = TVButton(String(localized: "What Is Flaccy Server?"), symbol: "questionmark.circle") { [weak self] in
        self?.navigationController?.pushViewController(TVSetupGuideViewController(), animated: true)
    }
    private lazy var settings: TVButton = {
        let button = TVButton(nil, symbol: "gearshape", style: .round(56)) { [weak self] in
            self?.navigationController?.pushViewController(TVSettingsViewController(), animated: true)
        }
        button.accessibilityLabel = HomeCopy.settings
        return button
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        hero.surface = .dark
        hero.show(PaywallHeroStage.waveform)
        let title = UILabel.tv(String(localized: "Your music, on the big screen"), font: TVFont.hero, lines: 2, alignment: .center)
        title.accessibilityTraits = .header
        let body = UILabel.tv(TVServerCopy.pitch, font: TVFont.body, color: TVColor.secondInk, lines: 3, alignment: .center)
        let buttons = TVButtonRow(spacing: 40, room: TVMetrics.room, [connect, sample, guide])
        let words = UIStackView.tv(.vertical, spacing: 22, alignment: .center, [title, body, buttons])
        words.setCustomSpacing(56, after: body)
        view.add(hero, words, settings)
        NSLayoutConstraint.activate([
            hero.topAnchor.constraint(equalTo: view.topAnchor, constant: 40),
            hero.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            hero.widthAnchor.constraint(equalToConstant: 1100),
            hero.bottomAnchor.constraint(equalTo: words.topAnchor, constant: -20),
            body.widthAnchor.constraint(lessThanOrEqualToConstant: 1180),
            words.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            words.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -100),
            settings.topAnchor.constraint(equalTo: view.topAnchor, constant: 40),
            settings.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -60)
        ])
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { [connect] }
}
