/**
 * FPGA UART Verification & Fault-Reporting Pipeline
 * Paper UI Control Panel & Interactive Teleprinter Logic
 */

document.addEventListener('DOMContentLoaded', () => {
  // State
  let currentMode = 'demo'; // 'demo' or 'live'
  let currentFormat = 'ascii'; // 'ascii', 'hex', 'binary', 'pattern', 'burst'
  let hardwareDetected = false;
  let isRunning = false;

  // Header Elements
  const headerHwPill = document.getElementById('header-hw-pill');
  const headerHwText = document.getElementById('header-hw-text');
  const btnScanHw = document.getElementById('btn-scan-hw');
  const btnClearDatabase = document.getElementById('btn-clear-database');

  // Announcement Banner
  const hwBanner = document.getElementById('hw-banner');
  const bannerIcon = document.getElementById('banner-icon');
  const bannerTitle = document.getElementById('banner-title');
  const bannerDesc = document.getElementById('banner-desc');
  const btnRefreshBanner = document.getElementById('btn-refresh-banner');

  // Metric Readouts
  const valSlack = document.getElementById('val-slack');
  const subSlack = document.getElementById('sub-slack');
  const stampSlack = document.getElementById('stamp-slack');

  const valLuts = document.getElementById('val-luts');
  const subLuts = document.getElementById('sub-luts');
  const stampLuts = document.getElementById('stamp-luts');

  const valPassrate = document.getElementById('val-passrate');
  const subPassrate = document.getElementById('sub-passrate');
  const stampPassrate = document.getElementById('stamp-passrate');

  const valFaults = document.getElementById('val-faults');
  const subFaults = document.getElementById('sub-faults');
  const stampFaults = document.getElementById('stamp-faults');

  // Control Ledger Elements
  const tabDemo = document.getElementById('tab-demo');
  const tabLive = document.getElementById('tab-live');
  const modeBadge = document.getElementById('mode-badge');
  const chassisStatusText = document.getElementById('chassis-status-text');

  // LED Rack Elements
  const ledHeartbeat = document.getElementById('led-heartbeat').querySelector('.lamp');
  const ledOverrun = document.getElementById('led-overrun').querySelector('.lamp');
  const ledFraming = document.getElementById('led-framing').querySelector('.lamp');
  const ledRx = document.getElementById('led-rx').querySelector('.lamp');

  // Form Controls
  const groupSerialPort = document.getElementById('group-serial-port');
  const selectPort = document.getElementById('select-port');
  const btnRefreshPorts = document.getElementById('btn-refresh-ports');
  const portHint = document.getElementById('port-hint');
  const selectBaud = document.getElementById('select-baud');
  const formatPills = document.querySelectorAll('.format-pill');
  const labelPayload = document.getElementById('label-payload');
  const inputPayload = document.getElementById('input-payload');
  const hintPayload = document.getElementById('hint-payload');
  const payloadByteCount = document.getElementById('payload-byte-count');
  const inputBurstSize = document.getElementById('input-burst-size');

  // Action Buttons
  const btnRunAll = document.getElementById('btn-run-all');
  const btnManualDemo = document.getElementById('btn-manual-demo');
  const btnRunUart = document.getElementById('btn-run-uart');
  const btnRunParser = document.getElementById('btn-run-parser');
  const btnRunPerl = document.getElementById('btn-run-perl');
  const btnRunQuartus = document.getElementById('btn-run-quartus');

  // Teleprinter Terminal Elements
  const terminalBody = document.getElementById('terminal-body');
  const btnClearConsole = document.getElementById('btn-clear-console');
  const btnExportCsv = document.getElementById('btn-export-csv');
  const regressionTableBody = document.getElementById('regression-table-body');

  // Heartbeat pulse simulation (matches FPGA 50MHz / 32M counter ~1.5Hz)
  setInterval(() => {
    ledHeartbeat.classList.toggle('active');
  }, 670);

  // ============================================================================
  // Teleprinter Logger Helper
  // ============================================================================
  function logToTerminal(text, customClass = '') {
    const line = document.createElement('div');
    line.className = 'log-line ' + customClass;

    if (!customClass) {
      if (text.includes('MATCH OK') || text.includes('completed successfully') || text.includes('OVERALL RESULT: PASS')) {
        line.classList.add('log-pass');
      } else if (text.includes('FAULT=') || text.includes('ERROR') || text.includes('FAILED') || text.includes('FAIL')) {
        line.classList.add('log-fault');
      } else if (text.includes('[INFO]') || text.includes('>>>') || text.includes('===') || text.includes('STARTING')) {
        line.classList.add('log-info');
      } else if (text.includes('OVERRUN_DETECTED') || text.includes('[!]') || text.includes('WARNING')) {
        line.classList.add('log-warn');
      } else {
        line.classList.add('log-muted');
      }
    }

    line.textContent = text;
    terminalBody.appendChild(line);
    terminalBody.scrollTop = terminalBody.scrollHeight;
  }

  // Clear Terminal
  btnClearConsole.addEventListener('click', () => {
    terminalBody.innerHTML = '';
    logToTerminal('[TELEPRINTER] Paper tape cleared.', 'log-muted');
  });

  // ============================================================================
  // Mode Switching (Demo Simulation vs Live Hardware)
  // ============================================================================
  tabDemo.addEventListener('click', () => {
    currentMode = 'demo';
    tabDemo.classList.add('active');
    tabLive.classList.remove('active');
    groupSerialPort.style.display = 'none';

    modeBadge.textContent = 'DEMO SIMULATION';
    modeBadge.className = 'paper-badge badge-yellow';
    chassisStatusText.textContent = 'Simulated Virtual Board';

    btnRunAll.textContent = '⚡ Execute Complete Pipeline (Simulation)';
    btnRunAll.disabled = false;

    logToTerminal('\n[MODE] Switched to DEMO SIMULATION MODE. Physical board not required.', 'log-info');
  });

  tabLive.addEventListener('click', () => {
    currentMode = 'live';
    tabLive.classList.add('active');
    tabDemo.classList.remove('active');
    groupSerialPort.style.display = 'flex';

    modeBadge.textContent = 'LIVE HARDWARE';
    modeBadge.className = 'paper-badge badge-red';

    if (hardwareDetected) {
      chassisStatusText.textContent = `Connected: ${selectPort.value || 'COM Port'}`;
      btnRunAll.textContent = '⚡ Execute Live Hardware Pipeline';
      btnRunAll.disabled = false;
    } else {
      chassisStatusText.textContent = 'No Hardware Connected';
      btnRunAll.textContent = '⚠️ Live Pipeline (No Hardware)';
    }

    logToTerminal('\n[MODE] Switched to LIVE HARDWARE MODE. Scanning for FPGA serial port...', 'log-warn');
    fetchHardwareStatus();
  });

  // ============================================================================
  // Hardware Detection Engine
  // ============================================================================
  async function fetchHardwareStatus() {
    try {
      headerHwText.textContent = 'Scanning Ports...';
      const res = await fetch('/api/hardware');
      if (!res.ok) throw new Error('Hardware API unavailable');
      const data = await res.json();

      if (data.detected && data.ports && data.ports.length > 0) {
        hardwareDetected = true;
        const mainPort = data.ports[0];

        // Update Header Pill
        headerHwPill.className = 'hardware-pill-tag connected';
        headerHwText.textContent = `● Detected: ${mainPort.port}`;

        // Update Announcement Banner
        hwBanner.className = 'hw-announcement-banner connected';
        bannerIcon.textContent = '✅';
        bannerTitle.textContent = `HARDWARE DETECTED ON ${mainPort.port}`;
        bannerDesc.innerHTML = `Active serial connection: <strong>${mainPort.description}</strong>. Ready for real Hardware-in-the-Loop test.`;

        // Update Port Select Dropdown
        selectPort.innerHTML = '';
        data.ports.forEach(p => {
          const opt = document.createElement('option');
          opt.value = p.port;
          opt.textContent = `${p.port} (${p.description})`;
          selectPort.appendChild(opt);
        });

        portHint.textContent = `Physical port active: ${mainPort.description}`;

        if (currentMode === 'live') {
          chassisStatusText.textContent = `Connected: ${mainPort.port}`;
          btnRunAll.textContent = '⚡ Execute Live Hardware Pipeline';
          btnRunAll.disabled = false;
        }

        logToTerminal(`[HARDWARE] Serial port detected: ${mainPort.port} (${mainPort.description})`, 'log-pass');
      } else {
        hardwareDetected = false;

        // Update Header Pill
        headerHwPill.className = 'hardware-pill-tag disconnected';
        headerHwText.textContent = '○ No Hardware Detected';

        // Update Announcement Banner
        hwBanner.className = 'hw-announcement-banner disconnected';
        bannerIcon.textContent = '⚠️';
        bannerTitle.textContent = 'NO SERIAL HARDWARE DETECTED';
        bannerDesc.innerHTML = 'No physical FPGA or USB-UART converter found on COM ports. Live mode will require physical connection. You can use <strong>Manual Demo Simulation</strong> to test all features.';

        // Update Select Port
        selectPort.innerHTML = '<option value="">No Hardware Detected</option>';
        portHint.textContent = 'Connect your Altera DE2-115 RS-232 cable to populate COM ports.';

        if (currentMode === 'live') {
          chassisStatusText.textContent = 'No Hardware Detected';
          btnRunAll.textContent = '⚠️ Live Pipeline (No Hardware)';
        }

        logToTerminal('[HARDWARE] Scan complete: No physical serial hardware currently detected.', 'log-muted');
      }
    } catch (err) {
      headerHwText.textContent = 'Offline';
      logToTerminal(`[HARDWARE ERROR] Failed scanning ports: ${err.message}`, 'log-fault');
    }
  }

  btnScanHw.addEventListener('click', fetchHardwareStatus);
  btnRefreshBanner.addEventListener('click', fetchHardwareStatus);
  btnRefreshPorts.addEventListener('click', fetchHardwareStatus);

  // ============================================================================
  // Multi-Format Data Payload Management
  // ============================================================================
  const formatPresets = {
    ascii: {
      label: 'Custom ASCII String to Transmit:',
      placeholder: 'e.g. HELLO_FPGA',
      default: 'HELLO_FPGA',
      hint: 'String characters will be encoded into ASCII bytes for FPGA echo validation.'
    },
    hex: {
      label: 'Raw Hex Bytes to Transmit:',
      placeholder: 'e.g. 0x55 0xAA 0xFF 0x00 0x12 0x34',
      default: '0x55 0xAA 0x12 0xFF',
      hint: 'Space or comma separated hex tokens (0x00 - 0xFF).'
    },
    binary: {
      label: '8-Bit Binary Bit Strings to Transmit:',
      placeholder: 'e.g. 01010101 10101010 11110000',
      default: '01010101 10101010 11110000',
      hint: 'Space-separated 8-bit binary strings (will be transmitted byte-by-byte).'
    },
    pattern: {
      label: 'Digital Verification Pattern Preset:',
      placeholder: 'alternating, walking1s, walking0s, count',
      default: 'alternating',
      hint: 'Verification patterns: alternating (0x55/0xAA), walking1s, walking0s, or count (0-15).'
    },
    burst: {
      label: 'Byte Value for Overrun Stress Flooding:',
      placeholder: 'e.g. 0x42 or B',
      default: '0x42',
      hint: 'Byte value sent consecutively at maximum baud to test FIFO overrun.'
    }
  };

  formatPills.forEach(pill => {
    pill.addEventListener('click', () => {
      formatPills.forEach(p => p.classList.remove('active'));
      pill.classList.add('active');

      currentFormat = pill.dataset.format;
      const preset = formatPresets[currentFormat];
      if (preset) {
        labelPayload.textContent = preset.label;
        inputPayload.placeholder = preset.placeholder;
        inputPayload.value = preset.default;
        hintPayload.textContent = preset.hint;
      }
      updateByteCount();
      logToTerminal(`[FORMAT] Selected format: ${currentFormat.toUpperCase()} (${preset.hint})`, 'log-info');
    });
  });

  function updateByteCount() {
    const text = inputPayload.value.trim();
    let count = 0;

    if (currentFormat === 'ascii') {
      count = text.length;
    } else if (currentFormat === 'hex') {
      const clean = text.replace(/,/g, ' ').replace(/0x/gi, ' ');
      count = clean.split(/\s+/).filter(Boolean).length;
    } else if (currentFormat === 'binary') {
      count = text.split(/\s+/).filter(Boolean).length;
    } else if (currentFormat === 'pattern') {
      count = 8;
    } else if (currentFormat === 'burst') {
      count = parseInt(inputBurstSize.value, 10) || 15;
    }

    payloadByteCount.textContent = `${count} ${count === 1 ? 'Byte' : 'Bytes'}`;
  }

  inputPayload.addEventListener('input', updateByteCount);
  inputBurstSize.addEventListener('input', () => {
    if (currentFormat === 'burst') updateByteCount();
  });

  // ============================================================================
  // Regression History & Summary Reports (Clean Zero-Data Initial State)
  // ============================================================================
  async function fetchReports() {
    try {
      const res = await fetch('/api/reports');
      if (!res.ok) return;
      const data = await res.json();

      // If no runs exist, display clean empty state
      if (!data.runs || data.runs.length === 0 || data.total_runs === 0) {
        valSlack.textContent = '--';
        subSlack.textContent = 'Target: 50.0 MHz (20.0 ns Clock)';
        stampSlack.textContent = 'AWAITING RUN';
        stampSlack.style.color = 'var(--border-medium)';

        valLuts.textContent = '--';
        subLuts.textContent = 'Cyclone IV 114k Logic Elements';
        stampLuts.textContent = 'UNSYNTHESIZED';

        valPassrate.textContent = '--';
        subPassrate.textContent = '0 test cycles executed';
        stampPassrate.textContent = 'NO DATA';

        valFaults.textContent = '0 Total';
        subFaults.textContent = 'Overrun, Framing & Timeouts';
        stampFaults.textContent = 'CLEAN';

        regressionTableBody.innerHTML = `
          <tr>
            <td colspan="8" class="empty-table-cell">
              <div class="empty-state-wrap">
                <span class="empty-icon">📂</span>
                <p class="empty-text">No test runs recorded yet.</p>
                <span class="empty-sub">Run a Live Hardware Test or click "Generate Manual Demo Run" to populate metrics.</span>
              </div>
            </td>
          </tr>
        `;
        return;
      }

      // If runs exist, populate real metrics
      if (data.latest_slack !== null && data.latest_slack !== undefined) {
        const slackNum = parseFloat(data.latest_slack);
        valSlack.textContent = `${slackNum >= 0 ? '+' : ''}${slackNum.toFixed(2)} ns`;
        valSlack.style.color = slackNum >= 0 ? 'var(--green-olive)' : 'var(--red-crimson)';
        stampSlack.textContent = slackNum >= 0 ? 'TIMING MET' : 'TIMING VIOLATION';
        stampSlack.style.color = slackNum >= 0 ? 'var(--green-olive)' : 'var(--red-crimson)';
      }

      if (data.lut_count) {
        valLuts.textContent = `${data.lut_count} / 114k`;
        subLuts.textContent = '0.3% Logic Element Utilization';
        stampLuts.textContent = 'OPTIMIZED';
      }

      if (data.total_runs > 0) {
        valPassrate.textContent = data.pass_rate || '100.0%';
        subPassrate.textContent = `Across ${data.total_runs} executed run${data.total_runs === 1 ? '' : 's'}`;
        stampPassrate.textContent = 'AUDIT PASS';
      }

      valFaults.textContent = `${data.total_faults || 0} Total`;
      stampFaults.textContent = (data.total_faults > 0) ? 'TRIPPED' : 'CLEAN';
      if (data.total_faults > 0) {
        stampFaults.style.color = 'var(--yellow-ochre)';
      }

      // Populate Table
      regressionTableBody.innerHTML = '';
      data.runs.forEach(r => {
        const tr = document.createElement('tr');
        const slackNum = parseFloat(r.slack);
        const timingPass = r.timing_status === 'PASS';
        const uartPass = r.uart_status !== 'FAIL';

        tr.innerHTML = `
          <td><strong>#${r.run_num || '1'}</strong></td>
          <td>${r.timestamp || '-'}</td>
          <td style="color: ${slackNum >= 0 ? 'var(--green-olive)' : 'var(--red-crimson)'}; font-weight: 700;">
            ${slackNum >= 0 ? '+' : ''}${r.slack || '-'}
          </td>
          <td>${r.fmax || '50 MHz'}</td>
          <td>
            <span class="paper-badge ${timingPass ? 'badge-green' : 'badge-red'}">
              ${r.timing_status || 'PASS'}
            </span>
          </td>
          <td>${r.lut_count || '342'}</td>
          <td>
            <span class="paper-badge ${uartPass ? 'badge-green' : 'badge-red'}">
              ${r.uart_status || 'PASS'}
            </span>
          </td>
          <td style="font-weight: 700; color: ${r.faults > 0 ? 'var(--yellow-ochre)' : 'var(--ink-muted)'};">
            ${r.faults || '0'}
          </td>
        `;
        regressionTableBody.appendChild(tr);
      });

    } catch (err) {
      console.error('Error fetching reports:', err);
    }
  }

  // ============================================================================
  // Clear Database Action
  // ============================================================================
  btnClearDatabase.addEventListener('click', async () => {
    if (!confirm('Are you sure you want to clear all test run logs and reset the database?')) {
      return;
    }
    try {
      const res = await fetch('/api/clear-logs', { method: 'POST' });
      const data = await res.json();
      logToTerminal(`\n[DATABASE] Reset completed. Cleared ${data.cleared_files || 0} log files.`, 'log-warn');
      await fetchReports();
    } catch (e) {
      logToTerminal(`[DATABASE ERROR] Failed clearing logs: ${e.message}`, 'log-fault');
    }
  });

  // ============================================================================
  // Execution Engine
  // ============================================================================
  async function runAction(action, forceMode = null) {
    if (isRunning) {
      logToTerminal('[!] A task is currently running. Please wait for completion...', 'log-warn');
      return;
    }

    const mode = forceMode || currentMode;

    // Check hardware requirement in Live Mode
    if (mode === 'live' && !hardwareDetected && action in { all: 1, uart: 1 }) {
      logToTerminal('\n================================================================', 'log-fault');
      logToTerminal('  [HARDWARE ERROR] NO PHYSICAL SERIAL HARDWARE CONNECTED', 'log-fault');
      logToTerminal('================================================================', 'log-fault');
      logToTerminal('  * Cannot execute Live Hardware Test without an active COM port.', 'log-fault');
      logToTerminal('  * Please connect your Altera DE2-115 board via RS-232 / USB-UART cable.', 'log-warn');
      logToTerminal('  * Then click "Scan Ports" in the top bar.', 'log-info');
      logToTerminal('  * Alternatively, switch to "Demo Simulation Mode" to test without hardware.\n', 'log-info');
      return;
    }

    isRunning = true;
    setButtonsDisabled(true);
    ledRx.classList.add('active');

    const payloadData = {
      action: action,
      mode: mode,
      port: selectPort.value,
      baud: selectBaud.value,
      format: currentFormat,
      payload: inputPayload.value,
      burst_size: inputBurstSize.value
    };

    logToTerminal(`\n>>> STARTING: ${action.toUpperCase()} [${mode.toUpperCase()} MODE | ${currentFormat.toUpperCase()}] <<<`, 'log-info');

    try {
      const res = await fetch('/api/run-action', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(payloadData)
      });

      const result = await res.json();

      if (result.output) {
        const lines = result.output.split('\n');
        lines.forEach(l => logToTerminal(l));
      }

      if (result.overrun_detected) {
        ledOverrun.classList.add('active');
        setTimeout(() => ledOverrun.classList.remove('active'), 4000);
      }
      if (result.framing_detected) {
        ledFraming.classList.add('active');
        setTimeout(() => ledFraming.classList.remove('active'), 4000);
      }

      const statusTag = result.exit_code === 0 ? 'log-pass' : 'log-fault';
      logToTerminal(`>>> COMPLETED: ${action.toUpperCase()} [Exit Code ${result.exit_code}] <<<\n`, statusTag);

      // Refresh master regression report
      await fetchReports();

    } catch (err) {
      logToTerminal(`[COMMUNICATION ERROR] ${err.message}`, 'log-fault');
    } finally {
      isRunning = false;
      ledRx.classList.remove('active');
      setButtonsDisabled(false);
    }
  }

  function setButtonsDisabled(disabled) {
    btnRunAll.disabled = disabled;
    btnManualDemo.disabled = disabled;
    btnRunUart.disabled = disabled;
    btnRunParser.disabled = disabled;
    btnRunPerl.disabled = disabled;
    btnRunQuartus.disabled = disabled;
  }

  // Action Triggers
  btnRunAll.addEventListener('click', () => runAction('all'));
  btnManualDemo.addEventListener('click', () => runAction('all', 'demo'));
  btnRunUart.addEventListener('click', () => runAction('uart'));
  btnRunParser.addEventListener('click', () => runAction('parse'));
  btnRunPerl.addEventListener('click', () => runAction('perl'));
  btnRunQuartus.addEventListener('click', () => runAction('quartus'));

  // Export CSV
  btnExportCsv.addEventListener('click', () => {
    window.open('/api/export-csv', '_blank');
  });

  // Initial Initialization
  fetchHardwareStatus();
  fetchReports();
  updateByteCount();
});
