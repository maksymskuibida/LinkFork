import AppKit
import SwiftUI

/// What the view reads and calls; the controller owns it (C-20).
@MainActor
final class WelcomeModel: ObservableObject {
  @Published var state: WelcomeState
  var perform: (WelcomeButton) -> Void = { _ in }
  var done: () -> Void = {}
  let icon: NSImage?

  init(state: WelcomeState, icon: NSImage?) {
    self.state = state
    self.icon = icon
  }
}

/// S-4: the app icon, the title, four step cards and Done. System text styles, colours and sizes only (R-11).
struct WelcomeView: View {
  @ObservedObject var model: WelcomeModel

  static let width: CGFloat = 560

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      header
      ForEach(WelcomeCard.cards(for: model.state), id: \.number) { card in
        StepCardView(card: card, perform: model.perform)
      }
      HStack {
        Spacer()
        Button(L10n.string(.welcomeButtonDone)) { model.done() }
          .buttonStyle(.borderedProminent)
          .keyboardShortcut(.defaultAction)
          .accessibilityLabel(L10n.string(.welcomeButtonDone))
      }
      .padding(.top, 4)
    }
    .padding(24)
    .frame(width: Self.width)
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let icon = model.icon {
        Image(nsImage: icon)
          .resizable()
          .frame(width: 64, height: 64)
          .accessibilityLabel(L10n.string(.welcomeA11yIcon))
      }
      Text(verbatim: L10n.string(.welcomeTitle))
        .font(.title)
        .foregroundStyle(.primary)
      Text(verbatim: L10n.string(.welcomeSubtitle))
        .font(.body)
        .foregroundStyle(.secondary)
    }
    .padding(.bottom, 4)
  }
}

struct StepCardView: View {
  let card: WelcomeCard
  let perform: (WelcomeButton) -> Void

  var body: some View {
    HStack(alignment: .center, spacing: 12) {
      symbol
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text(verbatim: card.title)
          .font(.headline)
          .foregroundStyle(.primary)
        Text(verbatim: card.body)
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        if let line = card.stateLine, !line.isEmpty {
          Text(verbatim: line)
            .font(.callout)
            .foregroundStyle(lineColor)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if !card.buttons.isEmpty {
        VStack(alignment: .trailing, spacing: 8) {
          ForEach(card.buttons, id: \.titleKey) { button in
            Button(button.title) { perform(button) }
              .buttonStyle(.bordered)
              .accessibilityLabel(button.title)
          }
        }
      }
    }
    .padding(14)
    .background(RoundedRectangle(cornerRadius: 12).fill(.quaternary))
    .accessibilityElement(children: .contain)
    .accessibilityLabel(card.accessibilityLabel)
  }

  private var lineColor: Color { card.tone == .attention ? .orange : .green }

  @ViewBuilder private var symbol: some View {
    switch card.symbol {
    case .number(let n):
      Image(systemName: "\(n).circle")
        .resizable().scaledToFit().foregroundStyle(.secondary)
    case .done:
      Image(systemName: "checkmark.circle.fill")
        .resizable().scaledToFit().foregroundStyle(.green)
    case .attention:
      Image(systemName: "exclamationmark.circle.fill")
        .resizable().scaledToFit().foregroundStyle(.orange)
    case .progress:
      ProgressView().controlSize(.small)
    }
  }
}
