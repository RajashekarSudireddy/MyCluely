export function BuildArchitecture() {
  return (
    <section className="section" id="build" aria-labelledby="build-h">
      <div className="wrap grid fill">
        <div className="span-5 split-col">
          <h2 id="build-h">Built for macOS with swiftc</h2>
          <p className="t-lead">
            Targets macOS 14.0+ with Swift 6 strict concurrency and Hardened Runtime signing. Run all
            nine offline test suites, build the ~4.4 MB bundle, and launch locally.
          </p>
          <div className="split-col__end">
            <dl className="stats">
              <div>
                <dt>Signed macOS bundle</dt>
                <dd className="t-stat">~4.4 MB</dd>
              </div>
              <div>
                <dt>Offline swiftc suites</dt>
                <dd className="t-stat">9 suites</dd>
              </div>
              <div>
                <dt>Settings Cmd+, sheet</dt>
                <dd className="t-stat">420x640</dd>
              </div>
            </dl>
            <p className="mt-5">
              <a className="btn btn--primary" href="#modes">
                Inspect BYOK provider modes
              </a>
            </p>
          </div>
        </div>

        <div
          className="span-6 start-7 frame frame--split frame--lit frame--fill"
          role="img"
          aria-label="Terminal running ./Scripts/check.sh and launching MyCluely.app"
        >
          <div className="stage">
            <div className="at-rise fit">
              <div className="ui ui-panel ui-term" data-ui="terminal-run">
                <div className="ui-term__head">
                  <span className="ui-dots" aria-hidden="true">
                    <i />
                    <i />
                    <i />
                  </span>
                  <span className="ui-term__title">MyCluely</span>
                  <span className="ui-meta">zsh</span>
                  <span className="ui-spacer" />
                  <span className="ui-chip ui-chip--plain ui-term__branch">
                    <svg
                      viewBox="0 0 16 16"
                      aria-hidden="true"
                      fill="none"
                      stroke="currentColor"
                      strokeWidth="1.5"
                      strokeLinecap="round"
                      strokeLinejoin="round"
                    >
                      <circle cx="5" cy="3.5" r="1.5" />
                      <circle cx="5" cy="12.5" r="1.5" />
                      <circle cx="11" cy="5.5" r="1.5" />
                      <path d="M5 5v6M11 7c0 2.6-6 1.8-6 4" />
                    </svg>
                    main
                  </span>
                </div>
                <div className="ui-term__screen" data-term-screen="">
                  <div className="ui-term__track" data-term-track="">
                    <div className="ui-term__ln ui-term__cmd">
                      <span className="ui-term__cwd">
                        ~/MyCluely
                      </span>
                      <span className="ui-term__sig">$</span>
                      <span className="ui-term__typed" data-term-cmd="">
                        ./Scripts/check.sh
                      </span>
                    </div>
                    <div className="ui-term__ln ui-term__meter" data-term-out="" data-term-meter="">
                      <span className="ui-term__bar" style={{ ["--p" as string]: 1 }}>
                        <i />
                      </span>
                      <span className="ui-term__count" data-term-count="">
                        4 of 4 stages
                      </span>
                    </div>
                    <div className="ui-term__ln ui-term__log" data-term-out="" data-term-step="">
                      <svg className="ui-term__tick" viewBox="0 0 16 16" aria-hidden="true">
                        <path d="m3.5 8.4 2.8 2.8 6.2-6.4" />
                      </svg>
                      <span className="ui-term__path">Scripts/test_security.sh</span>
                      <span className="ui-term__n">9 suites</span>
                      <span className="ui-term__t">1.12s</span>
                    </div>
                    <div className="ui-term__ln ui-term__log" data-term-out="" data-term-step="">
                      <svg className="ui-term__tick" viewBox="0 0 16 16" aria-hidden="true">
                        <path d="m3.5 8.4 2.8 2.8 6.2-6.4" />
                      </svg>
                      <span className="ui-term__path">Scripts/build.sh (arm64)</span>
                      <span className="ui-term__n">~4.4 MB</span>
                      <span className="ui-term__t">1.86s</span>
                    </div>
                    <div className="ui-term__ln ui-term__log" data-term-out="" data-term-step="">
                      <svg className="ui-term__tick" viewBox="0 0 16 16" aria-hidden="true">
                        <path d="m3.5 8.4 2.8 2.8 6.2-6.4" />
                      </svg>
                      <span className="ui-term__path">Scripts/security_scan.py</span>
                      <span className="ui-term__n">clean</span>
                      <span className="ui-term__t">210ms</span>
                    </div>
                    <div className="ui-term__ln ui-term__log" data-term-out="" data-term-step="">
                      <svg className="ui-term__tick" viewBox="0 0 16 16" aria-hidden="true">
                        <path d="m3.5 8.4 2.8 2.8 6.2-6.4" />
                      </svg>
                      <span className="ui-term__path">./Scripts/run.sh</span>
                      <span className="ui-term__n">ready</span>
                      <span className="ui-term__t">190ms</span>
                    </div>
                    <div className="ui-term__ln ui-term__gap" data-term-out="" aria-hidden="true" />
                    <div className="ui-term__ln ui-term__sum" data-term-out="">
                      <span className="ui-term__key">Keychain</span>
                      <span className="ui-term__val">Zero SecItem</span>
                      <span className="ui-term__dim">(CryptoKit)</span>
                    </div>
                    <div className="ui-term__ln ui-term__sum" data-term-out="">
                      <span className="ui-term__key">Archive</span>
                      <span className="ui-term__val">MyCluely.zip</span>
                      <span className="ui-term__dim">(1.7 MB)</span>
                    </div>
                    <div className="ui-term__ln ui-term__done" data-term-out="" data-term-done="">
                      <span className="ui-term__ok">
                        <svg viewBox="0 0 16 16" aria-hidden="true">
                          <path d="m4.5 8.3 2.4 2.4 4.6-5" />
                        </svg>
                      </span>
                      <b>Done</b>
                      <span className="ui-term__dim">in 3.38s</span>
                    </div>
                    <div className="ui-term__ln ui-term__cmd" data-term-next="">
                      <span className="ui-term__cwd">~/MyCluely</span>
                      <span className="ui-term__sig">$</span>
                      <span className="ui-term__typed" />
                      <i className="ui-term__caret" aria-hidden="true" />
                    </div>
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
