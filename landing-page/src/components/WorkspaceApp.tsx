const WORKSPACE_ROWS = [
  { init: "RN", tone: "1", who: "Ravi Nair", sub: "Per-tenant token bucket isolation · SCK", st: "Queued", stClass: "", age: "2m" },
  { init: "HC", tone: "3", who: "Hannah Cho", sub: "ScreenCaptureKit TCC entitlement · Mix", st: "Queued", stClass: "", age: "5m" },
  { init: "DP", tone: "4", who: "David Park", sub: "gRPC deadline propagation · REST", st: "Queued", stClass: "", age: "8m" },
  { init: "SP", tone: "2", who: "Samir Patel", sub: "HKDF-SHA256 salt rotation · Firestore", st: "Streaming", stClass: "is-you", age: "11m" },
  { init: "CE", tone: "5", who: "Claire Evans", sub: "OAuth 2.0 PKCE ephemeral session", st: "Answered", stClass: "is-done", age: "14m" },
  { init: "KS", tone: "3", who: "Kenji Sato", sub: "16 kHz unity-gain ring buffer drain", st: "Answered", stClass: "is-done", age: "19m" },
  { init: "OB", tone: "1", who: "Owen Brooks", sub: "Swift 6 actor epoch cancellation", st: "Answered", stClass: "is-done", age: "23m" },
  { init: "MN", tone: "4", who: "Marta Novak", sub: "OpenRouter model fallback chain", st: "Answered", stClass: "is-done", age: "27m" },
  { init: "LM", tone: "2", who: "Lucas Meyer", sub: "SFSpeechRecognizer 1.1s debounce", st: "Answered", stClass: "is-done", age: "34m" },
];

export function WorkspaceApp() {
  return (
    <section className="section" id="workspace" aria-labelledby="workspace-h">
      <div className="wrap">
        <div className="grid grid--top">
          <div className="span-5">
            <h2 id="workspace-h">MyCluely Workspace in one AppKit window</h2>
          </div>
          <div className="span-6 start-7">
            <p className="t-lead">
              Switch between Live Session, Recent Answers, Floating HUD View, and Settings inside a
              1020x720 window. Closing stops capture while minimizing keeps the audio session live.
            </p>
            <p className="mt-4">
              <a className="link" href="#features">
                Inspect HUD and privacy controls
              </a>
            </p>
          </div>
        </div>

        <div
          className="ui app fill"
          role="img"
          aria-label="MyCluely 1020x720 workspace showing sidebar destinations, queued Q&A rows, and live call response stream"
          data-ui-pause-host=""
        >
          <div className="app__pane app__pane--list">
            <div
              className="ui ui-panel ui-win"
              data-ui="window"
              data-open="Queued"
              data-work="Streaming"
              data-done="Answered"
            >
              <div className="ui-win__bar">
                <span className="ui-dots" aria-hidden="true">
                  <i />
                  <i />
                  <i />
                </span>
                <span className="ui-win__crumb">
                  <svg className="ui-brand" aria-hidden="true" viewBox="0 0 24 24" fill="currentColor">
                    <rect x="2" y="3" width="20" height="5" rx="2.5" />
                    <rect x="2" y="9.5" width="14" height="5" rx="2.5" />
                    <rect x="2" y="16" width="8" height="5" rx="2.5" />
                  </svg>
                  Workspace <i>/</i> <b>Live Session</b>
                </span>
                <span className="ui-spacer" />
                <span className="ui-win__search" aria-hidden="true">
                  <svg className="ui-icon" viewBox="0 0 16 16">
                    <circle cx="7" cy="7" r="4.5" />
                    <path d="m10.5 10.5 3 3" />
                  </svg>
                  <span className="ui-win__ph">Filter</span>
                  <span className="ui-kbd">/</span>
                </span>
              </div>
              <div className="ui-win__body">
                <nav className="ui-win__side" aria-hidden="true">
                  <span className="ui-win__nav is-on">
                    <svg className="ui-icon" viewBox="0 0 16 16">
                      <path d="M2.5 9h3l1 1.5h3l1-1.5h3" />
                      <path d="M2.5 9 4 3.5h8L13.5 9v3.5h-11z" />
                    </svg>
                    Live<em>16k</em>
                  </span>
                  <span className="ui-win__nav">
                    <svg className="ui-icon" viewBox="0 0 16 16">
                      <circle cx="8" cy="6" r="2.5" />
                      <path d="M3.5 13.5c.6-2.3 2.4-3.5 4.5-3.5s3.9 1.2 4.5 3.5" />
                    </svg>
                    Answers<em>30</em>
                  </span>
                  <span className="ui-win__nav">
                    <svg className="ui-icon" viewBox="0 0 16 16">
                      <circle cx="8" cy="8" r="5.5" />
                      <path d="M8 5v3l2 1.5" />
                    </svg>
                    HUD<em>440</em>
                  </span>
                  <span className="ui-win__nav">
                    <svg className="ui-icon" viewBox="0 0 16 16">
                      <path d="m3.5 8.4 2.8 2.8 6.2-6.4" />
                    </svg>
                    Settings
                  </span>
                  <span className="ui-win__label">Meters</span>
                  <span className="ui-win__nav">
                    <span className="ui-win__hash">#</span>RMS
                  </span>
                  <span className="ui-win__nav">
                    <span className="ui-win__hash">#</span>Vault
                  </span>
                </nav>
                <div className="ui-win__main">
                  <div className="ui-win__cols" aria-hidden="true">
                    <span>Speaker</span>
                    <span>Detected Prompt</span>
                    <span>State</span>
                    <span>Age</span>
                  </div>
                  <ul className="ui-win__rows">
                    {WORKSPACE_ROWS.map((row) => (
                      <li className="ui-win__row" data-row="" key={row.who}>
                        <span className="ui-avatar" data-tone={row.tone}>
                          {row.init}
                        </span>
                        <span className="ui-win__who">{row.who}</span>
                        <span className="ui-win__sub">{row.sub}</span>
                        <span className={`ui-win__st ${row.stClass}`.trim()} data-st="">
                          {row.st}
                        </span>
                        <span className="ui-win__age">{row.age}</span>
                      </li>
                    ))}
                  </ul>
                </div>
              </div>
            </div>
          </div>

          <div className="app__pane app__pane--open" data-ui-loop="">
            <div className="ui ui-panel ui-chat" data-ui="chat">
              <div className="ui-head">
                <span className="ui-agent" aria-hidden="true" />
                <div className="ui-title">Gemini 4 Live</div>
                <span className="ui-chat__online">Connected · 16 kHz</span>
                <span className="ui-spacer" />
                <span className="ui-chat__tool" aria-hidden="true">
                  <svg className="ui-icon" viewBox="0 0 16 16">
                    <path d="M3 8h10M8 3v10" transform="rotate(45 8 8)" />
                  </svg>
                </span>
              </div>
              <div className="ui-chat__body">
                <div className="ui-chat__day">Live call · Mic + ScreenCaptureKit</div>
                <div className="ui-msg ui-msg--me" data-chat-q="">
                  <span className="ui-msg__text">
                    How do we rotate HKDF salts without breaking synced Firestore BYOK credentials?
                  </span>
                </div>
                <div className="ui-msg ui-msg--bot" data-chat-a="">
                  <span className="ui-agent ui-msg__av" aria-hidden="true" />
                  <span className="ui-msg__col">
                    <span className="ui-chat__answer">
                      Store per-ciphertext <b>HKDF-SHA256</b> salt and nonce alongside version tag{" "}
                      <b>aes-gcm-hkdf-sha256-v1</b> inside <b>users/&#123;uid&#125;</b>. New writes rotate keys in RAM with zero Keychain access.
                    </span>
                    <span className="ui-chat__srcs">
                      <span className="ui-chat__src">
                        <svg className="ui-icon" viewBox="0 0 16 16">
                          <path d="M4 2.5h5l3 3v8H4z" />
                          <path d="M9 2.5v3h3" />
                        </svg>
                        mycluely-store
                      </span>
                      <span className="ui-chat__src">
                        <svg className="ui-icon" viewBox="0 0 16 16">
                          <path d="M8 2 13 4.5v3.8c0 3-2.1 5.1-5 6.2-2.9-1.1-5-3.2-5-6.2V4.5z" />
                        </svg>
                        CryptoKit AES-GCM
                      </span>
                    </span>
                  </span>
                </div>
                <div className="ui-msg ui-msg--me">
                  <span className="ui-msg__text">
                    Show Pill dimensions and screen-share exclusion status.
                  </span>
                </div>
                <div className="ui-msg ui-msg--bot">
                  <span className="ui-agent ui-msg__av" aria-hidden="true" />
                  <span className="ui-msg__col">
                    <span className="ui-chat__answer">
                      Full panel: <b>440 pt</b> wide. Pill mode: <b>340x52 pt</b>. SharingType stays{" "}
                      <b>.none</b> across Spaces via Cmd+Shift+H.
                    </span>
                  </span>
                </div>
              </div>
              <div className="ui-chat__input">
                <span className="ui-chat__ph">Ask follow-up or toggle capture with Cmd+Shift+P</span>
                <span className="ui-chat__send" aria-hidden="true">
                  <svg viewBox="0 0 16 16" width="14" height="14">
                    <path
                      d="M8 13V3.5M3.8 7.5 8 3.3l4.2 4.2"
                      fill="none"
                      stroke="currentColor"
                      strokeWidth="1.7"
                      strokeLinecap="round"
                      strokeLinejoin="round"
                    />
                  </svg>
                </span>
              </div>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
