/* eslint-disable @next/next/no-img-element */
export function ModesPricing() {
  return (
    <section className="section" id="modes" aria-labelledby="modes-h">
      <div className="wrap">
        <div className="section-head">
          <h2 id="modes-h">Gemini, OpenAI, and OpenRouter modes</h2>
          <p className="t-lead">
            Paste your own provider keys inside Settings (Cmd+,). Choose local Apple Speech
            recognition or direct bidirectional WebSocket audio streaming.
          </p>
        </div>
        <div className="grid">
          <article className="card card--plan span-4">
            <div className="mode-top">
              <div className="mode-icons" aria-hidden="true">
                <span className="mode-ic">
                  <img src="assets/icons/apple.svg" width={24} height={24} alt="" />
                </span>
                <span className="mode-ic">
                  <img src="assets/icons/gemini.svg" width={24} height={24} alt="" />
                </span>
              </div>
            </div>
            <h3>Apple Speech + Gemini REST</h3>
            <p>On-device SFSpeechRecognizer with a 1.1s debounce</p>
            <div className="price">
              <strong className="t-stat">Gemini 3.8</strong>
              <span className="muted">REST cascade</span>
            </div>
            <a className="btn btn--secondary" href="#build">
              Configure Local STT
            </a>
            <ul className="checks">
              <li>gemini-3.8-flash primary (0 budget)</li>
              <li>Fallback: flash-lite and gemini-3.8-pro</li>
              <li>Google Search grounding + tool retry</li>
              <li>x-goog-api-key header authentication</li>
            </ul>
          </article>

          <article className="card card--plan span-4 is-featured">
            <div className="mode-top">
              <div className="mode-icons" aria-hidden="true">
                <span className="mode-ic">
                  <img src="assets/icons/gemini.svg" width={24} height={24} alt="" />
                </span>
                <span className="mode-ic">
                  <img src="assets/icons/openai.svg" width={24} height={24} alt="" />
                </span>
              </div>
              <span className="badge">Lowest latency</span>
            </div>
            <h3>Gemini &amp; OpenAI Live</h3>
            <p>Bidirectional WebSocket audio at 16–24 kHz</p>
            <div className="price">
              <strong className="t-stat">Live Audio</strong>
              <span className="muted">Gemini &amp; OpenAI</span>
            </div>
            <a className="btn btn--primary" href="#build">
              Stream Live Audio
            </a>
            <ul className="checks">
              <li>gemini-4-live &amp; 2,048-token thinking</li>
              <li>gpt-live-1.1 &rarr; gpt-realtime-2.1 fallback</li>
              <li>24 kHz PCM upsampling and live playback</li>
              <li>Cmd+Shift+P global capture pause toggle</li>
            </ul>
          </article>

          <article className="card card--plan span-4">
            <div className="mode-top">
              <div className="mode-icons" aria-hidden="true">
                <span className="mode-ic">
                  <img src="assets/icons/openrouter.svg" width={24} height={24} alt="" />
                </span>
                <span className="mode-ic">
                  <img src="assets/icons/swift.svg" width={24} height={24} alt="" />
                </span>
              </div>
            </div>
            <h3>OpenRouter Multi-Model</h3>
            <p>Local Speech paired with curated routing IDs</p>
            <div className="price">
              <strong className="t-stat">Multi-Model</strong>
              <span className="muted">Catalog + Web</span>
            </div>
            <a className="btn btn--secondary" href="#build">
              Set OpenRouter Key
            </a>
            <ul className="checks">
              <li>openrouter/auto &amp; openrouter/auto:online</li>
              <li>anthropic/claude-3.7-sonnet &amp; gpt-4.1-mini</li>
              <li>perplexity/sonar-pro &amp; perplexity/sonar</li>
              <li>Grouped catalog + custom model field</li>
            </ul>
          </article>
        </div>
      </div>
    </section>
  );
}
