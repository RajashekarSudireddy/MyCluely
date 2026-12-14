export function Footer({ isSubpage = false }: { isSubpage?: boolean }) {
  const base = isSubpage ? "index.html" : "";

  return (
    <footer
      className="footer closing footer--dark ground-inverse"
      id="contact"
      aria-labelledby="close-h"
    >
      <div className="wrap">
        <div className="closing__cta close--type">
          <div className="section-head">
            <h2 id="close-h">Build MyCluely for macOS</h2>
            <p className="t-lead">
              Requires macOS 14.0+, Swift 6, and your Gemini, OpenAI, or OpenRouter API keys.
            </p>
          </div>
          <a className="btn btn--primary btn--xl btn--wide" href={`${base}#build`}>
            Build for macOS
            <svg className="m-arrow" viewBox="0 0 12 12" aria-hidden="true">
              <path className="m-arrow__stem" d="M1 6h8" />
              <path className="m-arrow__head" d="M4.5 2.5 8 6l-3.5 3.5" />
            </svg>
          </a>
        </div>

        <div className="closing__links">
          <div className="grid">
            <div className="span-4 stack-4">
              <a className="footer__mark" href={`${base}#top`}>
                <span className="mark" data-mark="stack" aria-hidden="true" />
                MyCluely
              </a>
              <p className="footer__lede">
                Signed Swift 6 speech workspace.
              </p>
            </div>
            <div className="span-2 footer__col">
              <h4>Workspace</h4>
              <ul>
                <li>
                  <a href={`${base}#workspace`}>Live Session</a>
                </li>
                <li>
                  <a href={`${base}#features`}>Floating HUD</a>
                </li>
              </ul>
            </div>
            <div className="span-2 footer__col">
              <h4>Models</h4>
              <ul>
                <li>
                  <a href={`${base}#modes`}>Gemini 4 Live</a>
                </li>
                <li>
                  <a href={`${base}#modes`}>OpenRouter</a>
                </li>
              </ul>
            </div>
            <div className="span-2 footer__col">
              <h4>Build</h4>
              <ul>
                <li>
                  <a href={`${base}#build`}>swiftc bundle</a>
                </li>
                <li>
                  <a href={`${base}#faq`}>Questions</a>
                </li>
              </ul>
            </div>
            <div className="span-2 footer__col">
              <h4>Legal</h4>
              <ul>
                <li>
                  <a href="privacy.html">Privacy</a>
                </li>
                <li>
                  <a href="terms.html">Terms</a>
                </li>
              </ul>
            </div>
          </div>

          <div className="footer__legal">
            <span>&copy; 2026 MyCluely · Product names and logos are trademarks of their owners.</span>
            <span>
              <a href="privacy.html">Privacy</a> &nbsp; <a href="terms.html">Terms</a>
            </span>
          </div>
        </div>
      </div>
    </footer>
  );
}
