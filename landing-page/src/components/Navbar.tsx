export function Navbar({ isSubpage = false }: { isSubpage?: boolean }) {
  const base = isSubpage ? "index.html" : "";

  return (
    <header className="nav nav--centre">
      <div className="wrap nav__bar">
        <a className="skip-link" href="#top">
          Skip to content
        </a>
        <a className="nav__logo" href={`${base}#top`}>
          <span className="mark" data-mark="stack" aria-hidden="true" />
          MyCluely
        </a>
        <nav className="nav__links" aria-label="Main">
          <div className="nav__item">
            <a className="nav__link" href={`${base}#workspace`}>
              Workspace
              <svg className="chev" viewBox="0 0 12 12" aria-hidden="true">
                <path
                  d="M3 4.5l3 3 3-3"
                  fill="none"
                  stroke="currentColor"
                  strokeWidth="1.5"
                  strokeLinecap="round"
                  strokeLinejoin="round"
                />
              </svg>
            </a>
            <div className="nav__menu">
              <div className="wrap grid">
                <div className="menu-col span-3">
                  <p className="t-label">Windows</p>
                  <a href={`${base}#workspace`}>
                    Live Session
                    <span>1020x720 workspace + meter</span>
                  </a>
                  <a href={`${base}#features`}>
                    Floating HUD
                    <span>440 pt full or 340x52 pt Pill</span>
                  </a>
                  <a href={`${base}#build`}>
                    Settings Vault
                    <span>420x640 Cmd+, panel</span>
                  </a>
                </div>
                <div className="menu-col span-3">
                  <p className="t-label">Engines</p>
                  <a href={`${base}#modes`}>
                    Gemini 4 Live
                    <span>Search grounding + extended thinking</span>
                  </a>
                  <a href={`${base}#modes`}>
                    OpenAI Live
                    <span>gpt-live-1.1 to gpt-realtime-2.1</span>
                  </a>
                  <a href={`${base}#modes`}>
                    OpenRouter
                    <span>Catalog picker + online search</span>
                  </a>
                </div>
                <a className="menu-card span-6" href={`${base}#features`}>
                  <div className="panel panel--inset">
                    <div className="stage">
                      <div className="at-center" style={{ ["--w" as string]: "320px" }}>
                        <div className="ui ui-panel" style={{ padding: "12px 14px" }}>
                          <div style={{ display: "flex", justifyContent: "space-between", fontWeight: 500 }}>
                            <span>Floating HUD · Cmd+Shift+H</span>
                            <span style={{ color: "var(--u-accent-text)" }}>Hidden</span>
                          </div>
                          <div style={{ marginTop: "6px", color: "var(--u-muted)", fontSize: "12px" }}>
                            NSWindow.SharingType.none · All Spaces overlay · 16 kHz unity mix
                          </div>
                        </div>
                      </div>
                    </div>
                  </div>
                  <h3>Screen-share invisible overlay</h3>
                  <p className="t-small muted">Toggle capture and stealth HUD globally from any call.</p>
                </a>
              </div>
            </div>
          </div>
          <div className="nav__item">
            <a className="nav__link" href={`${base}#features`}>
              Features
            </a>
          </div>
          <div className="nav__item">
            <a className="nav__link" href={`${base}#build`}>
              Architecture
            </a>
          </div>
          <div className="nav__item">
            <a className="nav__link" href={`${base}#modes`}>
              Modes
            </a>
          </div>
          <div className="nav__item">
            <a className="nav__link" href={`${base}#faq`}>
              FAQ
            </a>
          </div>
        </nav>
        <div className="nav__actions">
          <a className="nav__link" href={`${base}#modes`}>
            Models
          </a>
          <a className="btn btn--primary" href={`${base}#build`}>
            Build for macOS
          </a>
        </div>
        <button className="nav__toggle" type="button" aria-expanded="false" aria-label="Menu">
          <svg width="18" height="18" viewBox="0 0 18 18" aria-hidden="true">
            <path d="M2 5h14M2 13h14" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" />
          </svg>
        </button>
      </div>
    </header>
  );
}
