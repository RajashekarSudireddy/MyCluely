export function Hero() {
  return (
    <section className="hero hero--centred" data-enter="" aria-labelledby="hero-h">
      <div className="wrap">
        <div className="hero-text">
          <div className="hero__c">
            <a className="pill" href="#build">
              <span>Swift 6</span>
              <span className="muted">~4.4 MB</span>
            </a>
            <h1 id="hero-h" aria-label="macOS AI speech workspace for live calls">
              <span className="ly-mark" aria-hidden="true" /> macOS AI speech workspace for live calls
            </h1>
            <p className="hero__lead">
              Signed Swift 6 app captures mic and ScreenCaptureKit audio at 16 kHz, detects live
              questions, and streams answers from your own API keys.
            </p>
            <div className="btn-row">
              <a className="btn btn--primary" href="#build">
                Build for macOS
              </a>
              <a className="btn btn--secondary" href="#workspace">
                Explore architecture
              </a>
            </div>
          </div>
          <div
            className="hero__window"
            data-fx="gradient-mesh"
            data-fx-seed="62b5"
            role="img"
            aria-label="MyCluely Floating HUD showing an active ScreenCaptureKit call question and bullet answer"
          >
            <div className="ly-piece ui ui-panel hero-hud" aria-hidden="true">
              <div className="hero-hud__bar">
                <span className="hero-hud__title">Floating HUD · 440 pt</span>
                <span className="hero-hud__tag">SharingType.none</span>
                <span className="hero-hud__sp" />
                <span className="hero-hud__meta-right">Cmd+Shift+H · Cmd+Shift+P</span>
              </div>
              <div className="hero-hud__body">
                <div className="hero-hud__rail">
                  <div className="hero-hud__item is-on">
                    <b>Live Session</b>
                    <small>16 kHz SCK + Mic mix</small>
                  </div>
                  <div className="hero-hud__item">
                    <b>Recent Answers</b>
                    <small>RAM cap: 30 turns</small>
                  </div>
                  <div className="hero-hud__item">
                    <b>BYOK Vault</b>
                    <small>AES-GCM-256 · RAM</small>
                  </div>
                </div>
                <div className="hero-hud__main">
                  <div className="hero-hud__q">
                    How does MyCluely capture call audio with zero virtual driver?
                  </div>
                  <div className="hero-hud__meta">
                    Gemini 4 Live · ScreenCaptureKit · 142 ms
                  </div>
                  <div className="hero-hud__a">
                    <span>- Mixes AVAudioEngine mic + ScreenCaptureKit system audio at 16 kHz.</span>
                    <span>- Drains buffered call audio cleanly across a 180 ms mic stall.</span>
                    <span>- Hides HUD from video captures via NSWindow.SharingType.none.</span>
                  </div>
                  <div className="hero-hud__acts">
                    <span>340x52 Pill</span>
                    <span>Hide HUD</span>
                  </div>
                </div>
              </div>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
