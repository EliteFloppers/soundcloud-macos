import Foundation
@preconcurrency import WebKit

/// Keeps soundcloud.com on its dark theme and layers theme.css on top.
enum SiteTheme {
    static func install(into controller: WKUserContentController) {
        guard let url = Bundle.main.url(forResource: "theme", withExtension: "css"),
              let css = try? String(contentsOf: url, encoding: .utf8),
              let data = try? JSONEncoder().encode(css),
              let literal = String(data: data, encoding: .utf8) else {
            NSLog("SoundCloud: theme.css is missing from the app bundle")
            return
        }
        let source = """
        (() => {
          // Only the main site: sign-in popups (Google, Apple, secure.soundcloud.com) keep their own look.
          if (!['soundcloud.com', 'www.soundcloud.com', 'm.soundcloud.com'].includes(location.hostname)) return;
          const style = document.createElement('style');
          style.id = 'scd-theme';
          style.textContent = \(literal);
          document.documentElement.appendChild(style);
          const forceDark = () => {
            const body = document.body;
            if (body && !body.classList.contains('theme-dark')) {
              body.classList.remove('theme-light');
              body.classList.add('theme-dark');
            }
          };
          document.addEventListener('DOMContentLoaded', () => {
            forceDark();
            new MutationObserver(forceDark).observe(document.body, { attributes: true, attributeFilter: ['class'] });
          });
        })();
        """
        controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }
}
