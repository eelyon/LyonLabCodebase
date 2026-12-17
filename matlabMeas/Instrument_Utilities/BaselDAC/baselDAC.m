classdef baselDAC < handle
    %BASELDAC Interface class for the Physics Basel LNHR DAC IIa (SP 1085).
    %
    %   Written to mirror the structure of the lab's sigDAC class, so the
    %   calling conventions should feel familiar:
    %
    %       dac = baselDAC('COM3', 24, 'dac');          % RS-232
    %       dac = baselDAC('192.168.0.5', 24, 'dac');   % TCP/IP Telnet (preferred)
    %       dac = baselDAC('192.168.0.5', 24, 'dac', 'Transport', 'tcpclient');  % old transport
    %
    %       baselDACSetVoltage(dac, [1 2 3], [0.1 -0.2 1.5]);
    %       v = baselDACQueryVoltage(dac, 5);
    %       baselDACRampVoltage(dac, [1 2], [1.0 -1.0], 200, 2e-3);
    %       baselDACSetStatus(dac, 1:24, 'ON');
    %
    %   Hardware-timed 2D scan (STEP generator = slow x, AWG = fast y):
    %       s = baselDACFast2DSetup(dac, 3, [0 0.5], 50, 7, [-0.2 0.2], 1000, 20e-6);
    %       baselDACFast2DStart(dac);
    %       r = baselDACFast2DWait(dac);
    %
    %   Arbitrary waveforms:
    %       baselDACAWGUpload(dac, 'B', y);                   % volts, 2...65000 points
    %       baselDACAWGSetup(dac, 'B', 8, 'ClockPeriod', 50e-6, 'Cycles', 0);
    %       baselDACAWGStart(dac, 'B');  ...  baselDACAWGStop(dac, 'B');
    %
    %   IMPORTANT DIFFERENCES FROM THE ARDUINO sigDACs
    %   ----------------------------------------------
    %   1. All DAC channels power up switched OFF (output pulled to AGND
    %      through 1 MOhm || 22 nF). Writing a voltage to an OFF channel
    %      registers the value but produces no output. Use baselDACSetStatus.
    %   2. The device answers EVERY command with an error code / data string.
    %      That response must be read before the next command is sent
    %      (handshaking). This class always does a write/read pair.
    %   3. Voltages are sent as 24-bit HEX DAC codes, not as floats.
    %      1 LSB = 20 V / (2^24 - 1) = 1.192093 uV.
    %   4. The hardware RAMP generators (four: RMP-A..D) update at a fixed
    %      5 ms rate. Anything faster, or on more than four channels, is
    %      stepped from MATLAB (baselDACRampVoltage).
    %   5. Over RS-232 the receive buffer is 128 bytes, so multiple-SET
    %      strings are chunked to 125 characters. Over Telnet there is no such
    %      limit and updates are much faster - use Ethernet if you can.
    %   6. The DAC accepts only ONE Telnet connection. A connection left open
    %      by a crashed program blocks every new one until "Restart the
    %      device" -> "Restart Telnet now!" is selected on the front panel
    %      (outputs are not affected). Python/QCoDeS and MATLAB cannot share
    %      the Telnet port; RS-232 and Telnet can be open at the same time.
    %   7. Switching the bandwidth needs the channel OFF for ~0.5 s, during
    %      which its output is pulled to 0 V. baselDACSetBandwidth refuses to
    %      do that on a biased, ON channel unless told to.
    %
    %   CHANGES IN THIS VERSION (after comparison with the BASPI Python drivers
    %   LNHRDACII-qcodes v0.3.0 and LNHRDACII-tools v0.1.2)
    %   - Connection: single-connection aware (a stale handle in this MATLAB
    %     session is closed before reconnecting), explicit socket close,
    %     connect timeout, Nagle off, baselDACReconnect (read only, like
    %     BASPI's reconnect()), channel count auto-detected from "ALL M?",
    %     multi-line replies (IDN?, HEALTH?) read to completion.
    %   - Safety: NaN/Inf voltages are rejected (they used to clamp to +10 V
    %     or -10 V); channel modes (DAC/SYN/RMP/AWG/---) are tracked and checked
    %     before writing; software ramps start from the voltages read from the
    %     device, not from the cache; bandwidth changes are guarded.
    %   - Delays: CONTROL commands are spaced >= 10 ms (manual: <= 100 Hz) and
    %     followed by ctrlWait (default 200 ms, manual); queries are not
    %     delayed; the 200 ms BUSY rule after WAV->AWG writes is enforced.
    %   - New: AWG upload/setup/start/stop/read (WAV memory written with
    %     multiple-SET strings of up to 1000 points per transaction) and a
    %     hardware-timed fast 2D scan with optional adaptive shift and
    %     software/external line triggering. When a scan ends (or its setup
    %     fails) the RAMP/STEP generator is put back into RAMP mode and the
    %     AWG's auto-start/reload/polynomial flags are cleared; otherwise the
    %     next start of that AWG (e.g. by ccdShuttle) would restart the scan.
    %   - awgEpoch: per-board count of AWG/WAV/POLY configuration writes (and
    %     RMP STEP 1) sent through this object, so code that caches AWG
    %     settings (ccdShuttle) can tell that they were changed here.
    %   - Transport (Dec 2026): Telnet now uses a java.net.Socket by default,
    %     because tcpclient took ~14-15 ms per round trip on Windows against
    %     ~1 ms with java.net.Socket (measured); 'Transport','tcpclient' keeps
    %     the old transport. RS-232 is unchanged (serialport).
    %
    %   Command reference: LNHR DAC IIa Programmer's Manual, Rev. 2.1a
    %   (software release 3.5.xy); LNHR DAC IIa Commander Description 1.2a;
    %   LNHR DAC IIa User's Manual 1.3a.

    properties
        numChannels {mustBeNumeric}     % 12 or 24 (detected from the device)
        identifier                      % response to "IDN?" (may be multi-line)
        comPort                         % COM port name or IP address
        client                          % serialport, tcpclient or java.net.Socket object
        name                            % variable name in base workspace
        channelVoltages                 % 1 x numChannels cached voltages [V] (NaN = not readable)
        channelStatus                   % 1 x numChannels cellstr 'ON'/'OFF'
        channelBW                       % 1 x numChannels cellstr 'LBW'/'HBW'
        channelMode                     % 1 x numChannels cellstr DAC/SYN/RMP/AWG/---/ERR
        connectionType                  % 'serial' or 'tcpip'
        verbose = false                 % echo every command to the console
        ctrlWait (1,1) double {mustBeNonnegative} = 0.2   % [s] settle after CONTROL writes (manual: ~200 ms)
    end

    properties (SetAccess = private)
        scan = []                       % configuration/state of the last fast 2D scan
        cmdLog = {}                     % last LOGLENGTH commands sent (debugging)
        awgEpoch = [0 0]                % [lower upper] board: AWG/WAV/POLY config writes + RMP STEP 1
        transport = ''                  % 'java' | 'tcpclient' | 'serialport'
    end

    properties (Access = private)
        linkOpts = struct()             % BaudRate, TcpPort, Timeout, ConnectTimeout, Transport
        linkId = ''                     % identifies this object's entry in the connection registry
        tLastCtrl = []                  % tic of the last CONTROL command
        stepConvention = []             % STEP generator: increments = ST + stepConvention (0 or -1)
        ioJava = false                  % true: client is a java.net.Socket
        jOut = []                       % java.io.OutputStream of the socket
        jReader = []                    % java.io.BufferedReader (ISO-8859-1) on its input
    end

    properties (Constant, Access = private)
        LSBperVolt       = 838860.74    % DACval = (V + 10) * LSBperVolt
        VLIM             = 10           % +/- 10 V output range
        MAXSERIALCMD     = 125          % RS-232 receive buffer safety limit
        MAXMULTISET      = 1000         % SET commands per multiple-SET string (manual ch. 6)
        RAMPTICK         = 5e-3         % s, hardware ramp generator period
        CTRLMINGAP       = 0.01         % s, CONTROL commands at most ~100 Hz (manual ch. 4)
        BUSYDELAY        = 0.2          % s, before polling WAV BUSY after WRITE (manual 8.6.6)
        BWOFFTIME        = 0.5          % s, OFF time when switching bandwidth (Commander 4.1)
        LIVETOL          = 1e-3         % V, |V| above which an ON channel counts as biased
        MAXAWGPOINTS     = 65000        % AWG / WAV memory size (IIa)
        MINAUTOSTARTLINE = 6e-3         % s, minimum AWG period for reliable auto-start (8.3.1)
        STEPDELAY        = 7.5e-3       % s, typical AWG stop -> STEP update (5...10 ms)
        AUTOSTARTDELAY   = 5e-3         % s, STEP update -> AWG restart (keep AWG MEM)
        RELOADPERPOINT   = 45e-6        % s, per point when reloading WAV -> AWG (adaptive)
        SOFTRAMPPERIOD   = 5e-3         % s, step period of rate-limited software ramps
        LOGLENGTH        = 50
    end

    methods
        % ================================================================
        %  CONSTRUCTOR / DESTRUCTOR / CONNECTION
        % ================================================================
        function obj = baselDAC(port, numChannels, name, opts)
            % BASELDAC  Open a connection to an LNHR DAC IIa. Nothing is
            %   written to the DAC: the present state is read and shown.
            %   port        - 'COM3' etc. for RS-232, or '192.168.0.5' for Telnet
            %   numChannels - 12 or 24 (default 24; corrected from "ALL M?")
            %   name        - name of the variable in the base workspace
            %
            %   Name-value options:
            %     'BaudRate'       (default 115200) must match the device menu
            %     'TcpPort'        (default 23)
            %     'Timeout'        (default 5 s) per read
            %     'ConnectTimeout' (default 3 s) Telnet connect
            %     'Connection'     'auto' | 'serial' | 'tcpip'
            %     'Transport'      'auto' (default) | 'java' | 'tcpclient'.
            %                      Telnet: 'auto' = 'java' (java.net.Socket,
            %                      Nagle off), or tcpclient with a warning if
            %                      MATLAB has no Java; 'tcpclient' = MATLAB
            %                      tcpclient as before. RS-232: always serialport;
            %                      'java' is an error, 'tcpclient' is ignored.
            %     'Verbose'        (default false)
            %     'ShowState'      (default true) print channels that are ON,
            %                      biased or driven by a generator

            arguments
                port                (1,:) char
                numChannels         (1,1) {mustBeMember(numChannels,[12 24])} = 24
                name                (1,:) char = 'baselDAC'
                opts.BaudRate       (1,1) double = 115200
                opts.TcpPort        (1,1) double = 23
                opts.Timeout        (1,1) double {mustBePositive} = 5
                opts.ConnectTimeout (1,1) double {mustBePositive} = 3
                opts.Connection     (1,:) char {mustBeMember(opts.Connection,{'auto','serial','tcpip'})} = 'auto'
                opts.Transport      (1,:) char {mustBeMember(opts.Transport,{'auto','java','tcpclient'})} = 'auto'
                opts.Verbose        (1,1) logical = false
                opts.ShowState      (1,1) logical = true
            end

            obj.name        = name;
            obj.numChannels = numChannels;
            obj.verbose     = opts.Verbose;
            [obj.connectionType, obj.comPort] = baselDAC.resolveAddress(port, opts.Connection);
            if strcmp(obj.connectionType, 'serial') && strcmp(opts.Transport, 'java')
                error('baselDAC:badTransport', ...
                    ['''Transport'', ''java'' is for Telnet only; %s is an RS-232 ' ...
                     'connection (serialport). Omit ''Transport''.'], obj.comPort);
            end
            obj.linkOpts = struct('BaudRate', opts.BaudRate, 'TcpPort', opts.TcpPort, ...
                'Timeout', opts.Timeout, 'ConnectTimeout', opts.ConnectTimeout, ...
                'Transport', opts.Transport);

            obj.openLink();
            try
                obj.identifier = obj.identify();
                obj.detectChannelCount();
                obj.ensureCaches();
                baselDACGetConfig(obj);
            catch ME
                obj.closeLink();
                rethrow(ME);
            end

            fprintf('Connected: %s\n', baselDAC.firstLine(obj.identifier));
            if opts.ShowState
                fprintf('Present state (read only - nothing was written to the DAC):\n');
                obj.printStateSummary();
            end
        end

        function delete(obj)
            % Called automatically by clear - closes the socket / port.
            try
                obj.closeLink();
            catch
            end
        end

        function baselDACClose(obj)
            % BASELDACCLOSE  Explicitly release the port and the object.
            delete(obj);
        end

        function baselDACReconnect(obj, opts)
            % BASELDACRECONNECT  Re-open the link without changing any output.
            %   Use after a lost Telnet session (cable, timeout, PC sleep).
            %   If the DAC still holds the old session, select "Restart the
            %   device" -> "Restart Telnet now!" on the front panel during the
            %   retries; that does not affect the outputs.
            %
            %   baselDACReconnect(dac, 'Attempts', 5, 'Wait', 2)
            arguments
                obj
                opts.Attempts (1,1) double {mustBeInteger, mustBePositive} = 5
                opts.Wait     (1,1) double {mustBeNonnegative} = 2
            end
            obj.closeLink();
            lastErr = [];
            for k = 1:opts.Attempts
                try
                    obj.openLink();
                    obj.identifier = obj.identify();
                    baselDACGetConfig(obj);
                    fprintf('%s reconnected: %s\n', obj.name, baselDAC.firstLine(obj.identifier));
                    obj.printStateSummary();
                    return
                catch ME
                    lastErr = ME;
                    obj.closeLink();
                    if k < opts.Attempts
                        fprintf(['Reconnect attempt %d/%d failed: %s\n' ...
                                 '  If the DAC still holds a stale Telnet session, select\n' ...
                                 '  "Restart the device" -> "Restart Telnet now!" on its front panel.\n' ...
                                 '  Retrying in %.1f s ...\n'], k, opts.Attempts, ME.message, opts.Wait);
                        pause(opts.Wait);
                    end
                end
            end
            error('baselDAC:reconnectFailed', ...
                'All %d reconnect attempts to %s failed. Last error: %s', ...
                opts.Attempts, obj.comPort, lastErr.message);
        end

        function tf = baselDACIsConnected(obj)
            % BASELDACISCONNECTED  True if the DAC answers a cheap query.
            tf = false;
            try
                r = obj.rawQuery('1 S?');
                tf = ~isempty(r);
            catch
            end
        end

        % ================================================================
        %  MAIN DAC METHODS  (voltage set / query)
        % ================================================================
        function baselDACSetVoltage(obj, channels, voltages)
            % BASELDACSETVOLTAGE  Set one or more channels immediately.
            %   channels - vector of DAC channels (1...numChannels)
            %   voltages - matching vector of voltages [V], or a scalar
            %
            %   All channels are packed into one multiple-SET string, so the
            %   time skew across 24 channels is ~3.6 ms rather than ~24 ms.
            %   Refused before anything is sent if a channel is driven by a
            %   RAMP/STEP generator or an AWG (the device would answer error 5
            %   for that channel and still apply the others).
            %
            %   NOTE: this only produces an output on channels whose status
            %   is ON - see baselDACSetStatus.

            [channels, voltages] = obj.checkChannelsVoltages(channels, voltages);
            obj.assertWritable(channels);
            codes = baselDAC.volt2code(voltages);
            cmds = arrayfun(@(c, d) sprintf('%d %06X', c, d), channels, codes, ...
                'UniformOutput', false);
            obj.sendMultipleSet(cmds);

            obj.channelVoltages(channels) = voltages;
            obj.syncBaseWorkspace('channelVoltages');
        end

        function voltage = baselDACQueryVoltage(obj, channel)
            % BASELDACQUERYVOLTAGE  Read back the actual voltage on a channel.
            %   Uses "n V?" (value currently loaded into the DAC). NaN if the
            %   channel does not report a DAC value (e.g. driven by an AWG).
            %   For the registered-but-not-yet-applied value in synchronous
            %   mode use baselDACQueryRegisteredVoltage.

            obj.checkChannel(channel);
            if ~isscalar(channel)
                error('baselDAC:scalarChannel', 'Query one channel at a time (or use baselDACGetConfig).');
            end
            resp = obj.rawQuery(sprintf('%d V?', channel));
            voltage = baselDAC.hex2volt(resp);
            if isnan(voltage)
                warning('baselDAC:noDACValue', ...
                    'Channel %d answered "%s" to V? (no DAC value; driven by an AWG?).', channel, resp);
            end
            obj.channelVoltages(channel) = voltage;
            obj.syncBaseWorkspace('channelVoltages');
        end

        function voltage = baselDACQueryRegisteredVoltage(obj, channel)
            % BASELDACQUERYREGISTEREDVOLTAGE  Read the registered DAC value
            %   (the one waiting for a SYNC event in synchronous mode).
            obj.checkChannel(channel);
            resp = obj.rawQuery(sprintf('%d VR?', channel));
            voltage = baselDAC.hex2volt(resp);
        end

        function baselDACSetChannels(obj, voltage)
            % BASELDACSETCHANNELS  Set every channel to the same voltage.
            %   Uses the device's "ALL" command - a single transaction.
            [~, voltage] = obj.checkChannelsVoltages(1, voltage);
            obj.assertWritable(1:obj.numChannels);
            obj.sendSet(sprintf('ALL %s', baselDAC.volt2hex(voltage)));
            obj.channelVoltages(:) = voltage;
            obj.syncBaseWorkspace('channelVoltages');
        end

        function voltageArr = baselDACGetConfig(obj)
            % BASELDACGETCONFIG  Refresh the cached mode, voltage, status and
            %   bandwidth of every channel (four queries, ~4 ms over Telnet).
            %   The mode is read first: a channel driven by an AWG does not
            %   report a DAC value and is cached as NaN.
            obj.queryModes();
            obj.queryVoltages();
            obj.queryStatuses();
            obj.queryBandwidths();

            voltageArr = obj.channelVoltages;
            obj.syncBaseWorkspace('channelVoltages');
            obj.syncBaseWorkspace('channelStatus');
            obj.syncBaseWorkspace('channelBW');
        end

        function baselDACPrintConfig(obj)
            % BASELDACPRINTCONFIG  Pretty-print the channel state.
            baselDACGetConfig(obj);
            fprintf('\n%s (%s)\n', obj.name, obj.comPort);
            fprintf(' CH   Voltage [V]   Status   BW    Mode\n');
            fprintf('-----------------------------------------\n');
            for i = 1:obj.numChannels
                fprintf(' %2d   %+10.6f    %-6s   %-4s  %s\n', i, ...
                    obj.channelVoltages(i), obj.channelStatus{i}, obj.channelBW{i}, ...
                    obj.channelMode{i});
            end
            fprintf('\n');
        end

        % ================================================================
        %  STATUS / BANDWIDTH / MODE
        % ================================================================
        function baselDACSetStatus(obj, channels, status)
            % BASELDACSETSTATUS  Switch channel outputs ON or OFF.
            %   OFF pulls the output to AGND via 1 MOhm || 22 nF and turns
            %   off the front-panel LED.
            %
            %   baselDACSetStatus(dac, 1:24, 'ON')

            status = upper(status);
            if ~ismember(status, {'ON','OFF'})
                error('baselDAC:badStatus', 'Status must be ''ON'' or ''OFF''.');
            end

            if ischar(channels) && strcmpi(channels, 'ALL')
                obj.sendSet(sprintf('ALL %s', status));
                obj.channelStatus(:) = {status};
            else
                obj.checkChannel(channels);
                cmds = arrayfun(@(c) sprintf('%d %s', c, status), channels, ...
                    'UniformOutput', false);
                obj.sendMultipleSet(cmds);
                obj.channelStatus(channels) = {status};
            end
            obj.syncBaseWorkspace('channelStatus');
        end

        function status = baselDACQueryStatus(obj, channel)
            % BASELDACQUERYSTATUS  Read a channel's ON/OFF status.
            obj.checkChannel(channel);
            status = upper(obj.rawQuery(sprintf('%d S?', channel)));
            obj.channelStatus{channel} = status;
        end

        function baselDACSetBandwidth(obj, channels, bw, opts)
            % BASELDACSETBANDWIDTH  Select LBW (100 Hz) or HBW (100 kHz).
            %
            %   The manual asks for the channel to be OFF while the bandwidth
            %   is switched (glitch), and the Commander description adds a wait
            %   of >= 0.5 s before switching it ON again. While OFF the output
            %   is pulled to 0 V (1 MOhm || 22 nF, tau ~ 22 ms), so a biased
            %   gate jumps to ~0 V for that time. This method therefore
            %     - skips channels that already have the requested bandwidth,
            %     - refuses ON channels at |V| > 1 mV unless 'AllowAtVoltage'.
            %
            %   baselDACSetBandwidth(dac, [3 7], 'HBW')
            %   baselDACSetBandwidth(dac, 3, 'HBW', 'AllowAtVoltage', true)
            arguments
                obj
                channels double
                bw (1,:) char
                opts.AllowAtVoltage (1,1) logical = false
                opts.OffTime (1,1) double {mustBeNonnegative} = 0.5
            end

            bw = upper(bw);
            if ~ismember(bw, {'LBW','HBW'})
                error('baselDAC:badBW', 'Bandwidth must be ''LBW'' or ''HBW''.');
            end
            obj.checkChannel(channels);
            channels = unique(channels(:).', 'stable');

            obj.queryStatuses();
            obj.queryBandwidths();
            v = obj.queryVoltages();

            change = channels(~strcmp(obj.channelBW(channels), bw));
            if isempty(change)
                return
            end
            % A channel driven by a RAMP/STEP generator or an AWG reports no DAC
            % value (NaN): switching it OFF would cut a running sequence.
            obj.queryModes();                                          % cache may predate a START
            obj.assertWritable(change);
            wasOn = change(strcmp(obj.channelStatus(change), 'ON'));
            live  = wasOn(~(abs(v(wasOn)) <= obj.LIVETOL));            % NaN counts as biased
            if ~isempty(live) && ~opts.AllowAtVoltage
                error('baselDAC:bandwidthLive', ...
                    ['Changing the bandwidth of channel(s) %s needs them OFF for %.1f s,\n' ...
                     'during which the output is pulled to 0 V (1 MOhm || 22 nF).\n' ...
                     'They are ON at %s V. Ramp them to 0 V first, or pass ''AllowAtVoltage'', true.'], ...
                    mat2str(live), opts.OffTime, mat2str(v(live), 4));
            end

            if ~isempty(wasOn)
                obj.sendMultipleSet(arrayfun(@(c) sprintf('%d OFF', c), wasOn, 'UniformOutput', false));
                obj.channelStatus(wasOn) = {'OFF'};
            end
            obj.sendMultipleSet(arrayfun(@(c) sprintf('%d %s', c, bw), change, 'UniformOutput', false));
            obj.channelBW(change) = {bw};
            if ~isempty(wasOn)
                pause(opts.OffTime);
                obj.sendMultipleSet(arrayfun(@(c) sprintf('%d ON', c), wasOn, 'UniformOutput', false));
                obj.channelStatus(wasOn) = {'ON'};
            end
            obj.syncBaseWorkspace('channelStatus');
            obj.syncBaseWorkspace('channelBW');
        end

        function mode = baselDACQueryMode(obj, channel)
            % BASELDACQUERYMODE  Read the channel mode.
            %   'DAC' transparent, 'SYN' synchronous, 'RMP' ramp/step generator
            %   running, 'AWG' AWG running, 'ERR' fault, '---' blocked by
            %   AWG-only mode. Writing is refused (error 5) in RMP/AWG/---.
            obj.checkChannel(channel);
            mode = upper(obj.rawQuery(sprintf('%d M?', channel)));
            obj.channelMode{channel} = mode;
        end

        function baselDACInit(obj, opts)
            % BASELDACINIT  Bring the DAC to a known state.
            %   1. stop all RAMP/STEP generators and AWGs, disarm the external
            %      AWG triggers, instant update mode, AWG-normal mode, and wait
            %      until no channel is driven by a generator any more,
            %   2. ramp every ON channel to 'Voltage' at 'RampRate' (V/s),
            %   3. switch the bandwidth (OFF for 0.5 s) only if it changes,
            %   4. set all channels to 'Voltage' and 'Status'.
            %
            %   baselDACInit(dac)                                   % 0 V, LBW, ON
            %   baselDACInit(dac, 'Status','OFF', 'Bandwidth','HBW', 'RampRate', 0.5)
            %   'RampRate', Inf steps instead of ramping.
            arguments
                obj
                opts.Voltage   (1,1) double {mustBeFinite} = 0
                opts.Bandwidth (1,:) char {mustBeMember(opts.Bandwidth,{'LBW','HBW'})} = 'LBW'
                opts.Status    (1,:) char {mustBeMember(opts.Status,{'ON','OFF'})} = 'ON'
                opts.RampRate  (1,1) double {mustBePositive} = 1
            end
            if abs(opts.Voltage) > obj.VLIM
                error('baselDAC:vRange', 'Voltage must be within +/-10 V.');
            end

            % 1. generators off, triggers disarmed, instant mode
            obj.sendControl('RMP-ALL STOP');
            obj.sendControl('AWG-ALL STOP');
            awgs = obj.availableAWGs();
            for k = 1:numel(awgs)
                obj.sendControl(sprintf('AWG-%s TM 0', awgs{k}));
            end
            obj.sendControl('AWG-AB ONLY 0');
            obj.sendControl('UM-L 0');
            if obj.numChannels == 24
                obj.sendControl('AWG-CD ONLY 0');
                obj.sendControl('UM-H 0');
            end
            obj.waitForIdleModes(1:obj.numChannels, 5);
            baselDACGetConfig(obj);

            % 2. ramp the channels that are ON
            on = find(strcmp(obj.channelStatus, 'ON'));
            if ~isempty(on)
                obj.rampAtRate(on, opts.Voltage, opts.RampRate);
            end

            % 3. bandwidth (only if it changes anywhere)
            if any(~strcmp(obj.channelBW, opts.Bandwidth))
                obj.sendSet('ALL OFF');
                obj.sendSet(sprintf('ALL %s', opts.Bandwidth));
                pause(obj.BWOFFTIME);
            end

            % 4. final values
            obj.sendSet(sprintf('ALL %s', baselDAC.volt2hex(opts.Voltage)));
            obj.sendSet(sprintf('ALL %s', opts.Status));

            baselDACGetConfig(obj);
            fprintf('%s initialised: all channels %+.6f V, %s, %s\n', ...
                obj.name, opts.Voltage, opts.Bandwidth, opts.Status);
        end

        % ================================================================
        %  RAMPING
        % ================================================================
        function stats = baselDACRampVoltage(obj, channels, voltages, numSteps, dwellSec, opts)
            % BASELDACRAMPVOLTAGE  Software-stepped ramp: send a level, wait, repeat.
            %
            %   numSteps  number of increments (>= 1). dV = (target - start)/numSteps,
            %             levels start + k*dV, k = 1 ... numSteps; the first increment
            %             is applied at once (same convention as QDACRampVoltage).
            %   dwellSec  [s] fixed step-to-step interval, e.g. 4e-3: each level is
            %             sent Period after the previous one was sent; the reply is
            %             read inside that time and the rest is busy-waited
            %             (tic/toc, us resolution). A level whose reply takes longer than Period is
            %             followed at once by the next one, and the ramp warns
            %             (stats.lateSteps). Default = 5e-3, min. = 2e-3.
            %   'StartFrom'   'device' (default): read mode and voltage of every
            %                 channel from the DAC first (two queries, ~2 ms) and
            %                 refuse channels that are not in DAC mode.
            %                 'cache': use channelVoltages (fast; only when you
            %                 know nothing else has moved the outputs).
            %   'WarmUp'      with 'cache': one read-only query first, so the first
            %                 step is not slowed by an idle link. Default true.
            %
            %   stats  .tSend    [s] send time of each step, relative to step 1
            %          .tXfer    [s] write -> acknowledgement time of each step
            %                    ('Ack','end': write time only)
            %          .lateSteps  steps whose reply took longer than dwellSec
            arguments
                obj
                channels        double
                voltages        double
                numSteps        (1,1) double {mustBeInteger, mustBePositive}  = 100
                dwellSec        (1,1) double {mustBeNonnegative, mustBeFinite} = 2e-3
                opts.WarmUp     (1,1) logical = false
                opts.StartFrom  (1,:) char {mustBeMember(opts.StartFrom, {'device','cache'})} = 'device'
            end

            [channels, voltages] = obj.checkChannelsVoltages(channels, voltages);
            nCh = numel(channels);
            
            if dwellSec < 2e-3
                error('baselDAC:lowDwell', ...
                    'dwellSec = %.3g ms is too short; choose 2 ms or more.', 1e3 * dwellSec);
            end

            % --- start point (also warms up the link) -------------------------
            if strcmp(opts.StartFrom, 'device')
                vStart = obj.readStartVoltages(channels);               % [V]
            else
                obj.assertWritable(channels);
                vStart = obj.channelVoltages(channels);                 % [V]
                if any(~isfinite(vStart))
                    error('baselDAC:noStartVoltage', ...
                        ['Cached start voltage of channel(s) %s is not a number. ' ...
                         'Use ''StartFrom'',''device'' or baselDACGetConfig.'], ...
                        mat2str(channels(~isfinite(vStart))));
                end
                if opts.WarmUp
                    obj.rawQuery(sprintf('%d V?', channels(1)));        % read-only
                end
            end

            % --- precompute every command string before timing starts ------------
            frac    = (1:numSteps).' / numSteps;                        % numSteps x 1
            V       = vStart + frac .* (voltages - vStart);             % numSteps x nCh [V]
            codes   = baselDAC.volt2code(V);                            % errors on NaN/Inf
            hexS    = reshape(string(dec2hex(codes.', 6)), nCh, numSteps);
            stepStr = join(string(channels(:)) + " " + hexS, ";", 1);  % 1 x numSteps

            useFast = strcmp(obj.connectionType, 'tcpip') || ...
                      max(strlength(stepStr)) <= obj.MAXSERIALCMD;

            % --- send loop: write (+ acknowledge), then dwell or wait for the period -
            tSend = zeros(1, numSteps);                                 % [s]
            tXfer = zeros(1, numSteps);                                 % [s]
            tRamp = tic;
            for s = 1:numSteps
                tStep = tic;
                tSend(s) = toc(tRamp);
                if useFast
                    obj.fastSet(stepStr(s));
                else
                    obj.sendMultipleSet(cellstr(split(stepStr(s), ";")).');   % RS-232 chunking
                end
                tXfer(s) = toc(tRamp) - tSend(s);
                while toc(tStep) < dwellSec         % user's busy-wait (delay.m)
                end
            end

            obj.channelVoltages(channels) = voltages;
            obj.syncBaseWorkspace('channelVoltages');

            % lateSteps = [];
            lateSteps = find(tXfer > dwellSec);
            if ~isempty(lateSteps)
                warning('baselDAC:rampLate', ...
                    ['%d of %d levels took longer than the %.3g ms period (longest %.3g ms, ' ...
                     'step %d). See stats.lateSteps.'], ...
                    numel(lateSteps), numSteps, 1e3 * dwellSec, 1e3 * max(tXfer), ...
                    find(tXfer == max(tXfer), 1));
            end
            if nargout > 0
                stats = struct('tSend', tSend, 'tXfer', tXfer, 'period', diff(tSend), ...
                    'lateSteps', lateSteps);
            end
        end

        function baselDACRamp(obj, channel, voltage, rampTime, opts)
            % BASELDACRAMP  Hardware ramp on one channel using RMP-A...D.
            %
            %   channel  - DAC channel (1...24)
            %   voltage  - target (stop) voltage [V]
            %   rampTime - ramp duration [s], 0.05 ... 1e6, resolution 5 ms
            %
            %   Options:
            %     'Generator' 'A'|'B'|'C'|'D'   (default 'A')
            %     'StartVoltage'               (default: present voltage, read
            %                                   from the DAC; a different value
            %                                   makes the output jump - warned)
            %     'Shape'  0 = up-only (sawtooth), 1 = up-down (triangle)
            %     'Cycles' number of cycles, 0 = infinite (default 1)
            %     'Wait'   block until the generator returns to idle (default true)
            %
            %   While the ramp runs the channel reports mode 'RMP' and any
            %   SET command to it is refused with error code 5.

            arguments
                obj
                channel  (1,1) {mustBeInteger, mustBePositive}
                voltage  (1,1) double {mustBeFinite}
                rampTime (1,1) double {mustBePositive}
                opts.Generator    (1,1) char {mustBeMember(opts.Generator,{'A','B','C','D'})} = 'A'
                opts.StartVoltage double = []
                opts.Shape        (1,1) double {mustBeMember(opts.Shape,[0 1])} = 0
                opts.Cycles       (1,1) double {mustBeInteger, mustBeNonnegative} = 1
                opts.Wait         (1,1) logical = true
            end

            obj.checkChannel(channel);
            if rampTime < 0.05 || rampTime > 1e6
                error('baselDAC:rampTime', ...
                    'Ramp time must be between 0.05 s and 1e6 s (5 ms resolution).');
            end
            if abs(voltage) > obj.VLIM
                error('baselDAC:vRange', 'Voltage must be within +/-10 V.');
            end

            gen  = ['RMP-' opts.Generator];
            vNow = obj.readStartVoltages(channel);
            if isempty(opts.StartVoltage)
                vStart = vNow;
            else
                vStart = opts.StartVoltage;
                if ~isfinite(vStart) || abs(vStart) > obj.VLIM
                    error('baselDAC:vRange', 'StartVoltage must be finite and within +/-10 V.');
                end
                if abs(vStart - vNow) > obj.LIVETOL
                    warning('baselDAC:rampStartJump', ...
                        'StartVoltage %+.6f V differs from the present output %+.6f V: the output will jump.', ...
                        vStart, vNow);
                end
            end

            if obj.controlQueryNum([gen ' S?']) ~= 0
                error('baselDAC:rampBusy', '%s is not idle. Stop it first (baselDACStopRamps).', gen);
            end
            obj.sendControl(sprintf('%s CH %d', gen, channel));
            if obj.controlQueryNum([gen ' AVA?']) ~= 1
                error('baselDAC:rampBusy', ...
                    'DAC channel %d is not available for %s (in use by another RAMP/AWG).', ...
                    channel, gen);
            end

            obj.sendControl(sprintf('%s STEP 0',     gen));            % ramp, not step
            obj.sendControl(sprintf('%s STAV %.6f',  gen, vStart));
            obj.sendControl(sprintf('%s STOV %.6f',  gen, voltage));
            obj.sendControl(sprintf('%s RS %d',      gen, opts.Shape));
            obj.sendControl(sprintf('%s CS %d',      gen, opts.Cycles));
            obj.sendControl(sprintf('%s RT %.3f',    gen, rampTime));
            obj.sendControl(sprintf('%s START',      gen));
            obj.channelMode{channel} = 'RMP';

            if opts.Wait && opts.Cycles > 0
                t0 = tic;
                timeout = rampTime * opts.Cycles * (1 + opts.Shape) + 2;
                while toc(t0) < timeout
                    if obj.controlQueryNum([gen ' S?']) == 0, break; end   % 0 = idle
                    pause(0.05);
                end
                obj.queryModes();
                obj.queryVoltages();
                obj.syncBaseWorkspace('channelVoltages');
            end
        end

        function baselDACStopRamps(obj, generator)
            % BASELDACSTOPRAMPS  Stop one or all ramp/step generators.
            if nargin < 2 || isempty(generator)
                obj.sendControl('RMP-ALL STOP');
            else
                obj.sendControl(sprintf('RMP-%s STOP', upper(generator)));
            end
            obj.queryModes();
            obj.queryVoltages();
        end

        function state = baselDACRampState(obj, generator)
            % BASELDACRAMPSTATE  0 = idle, 1 = ramp up, 2 = ramp down, 3 = hold.
            state = obj.controlQueryNum(sprintf('RMP-%s S?', upper(generator)));
        end

        % ================================================================
        %  SYNCHRONOUS UPDATE
        % ================================================================
        function baselDACSetUpdateMode(obj, board, mode)
            % BASELDACSETUPDATEMODE  0 = instant (transparent), 1 = synchronous.
            %   board - 'L' (channels 1-12), 'H' (13-24)
            %
            %   In synchronous mode written values are only registered; they
            %   reach the outputs on the next baselDACSync call. The 200 ms
            %   the manual asks for before the first SYNC is covered by ctrlWait.
            board = upper(board);
            if ~ismember(board, {'L','H'})
                error('baselDAC:badBoard', 'Board must be ''L'' or ''H''.');
            end
            obj.sendControl(sprintf('UM-%s %d', board, mode), max(obj.ctrlWait, 0.2));
            obj.queryModes();
        end

        function baselDACSync(obj, board)
            % BASELDACSYNC  Trigger a synchronous update.
            %   board - 'L', 'H' or 'LH' (default 'LH')
            if nargin < 2 || isempty(board), board = 'LH'; end
            obj.sendControl(sprintf('SYNC-%s', upper(board)));
        end

        % ================================================================
        %  ARBITRARY WAVEFORM GENERATORS (AWG-A/B/E lower, C/D/F higher board)
        % ================================================================
        function info = baselDACAWGUpload(obj, awg, voltages, opts)
            % BASELDACAWGUPLOAD  Write a waveform [V] to WAV-x and copy it to AWG-x.
            %
            %   info = baselDACAWGUpload(dac, 'A', y)
            %
            %   y: 2 ... 65000 voltages within +/-10 V. The WAV memory is
            %   written with multiple-SET strings of up to 1000 points per
            %   transaction (BASPI's drivers write one point per transaction),
            %   then "C WAV-x WRITE" copies it to the AWG memory, which also
            %   sets the AWG memory size. The AWG must be stopped.
            %
            %   'ApplyPolynomial' (AWG-A..D only, default false) - apply POLY-x
            %   during the copy. Forced off by default so a polynomial left
            %   over from an adaptive scan cannot distort the waveform.
            %
            %   Set the clock period AFTER uploading (baselDACAWGSetup): with
            %   "C SWG ACLK 1" the WRITE adapts the AWG clock period, which is
            %   the "ghost" clock change BASPI's QCoDeS driver works around.
            %
            %   info: .awg .points .transferTime [s] .linearizationChannel
            %         (WAV LINCH?, 0 = no linearization applied)
            arguments
                obj
                awg (1,:) char
                voltages double
                opts.ApplyPolynomial (1,1) logical = false
            end

            g = obj.checkAWG(awg);
            y = double(voltages(:).');
            N = numel(y);
            if N < 2 || N > obj.MAXAWGPOINTS
                error('baselDAC:awgSize', 'A waveform needs 2 ... %d points (got %d).', obj.MAXAWGPOINTS, N);
            end
            if any(~isfinite(y)) || any(abs(y) > obj.VLIM)
                error('baselDAC:awgRange', 'Waveform values must be finite and within +/-10 V.');
            end
            if obj.controlQueryNum(sprintf('AWG-%s S?', g)) ~= 0
                error('baselDAC:awgRunning', 'AWG-%s is running. Stop it first (baselDACAWGStop).', g);
            end

            if any(strcmp(g, {'A','B','C','D'}))
                obj.sendControl(sprintf('AWG-%s AP %d', g, opts.ApplyPolynomial));
            elseif opts.ApplyPolynomial
                error('baselDAC:awgPoly', 'Only AWG-A ... AWG-D have a polynomial.');
            end

            % --- WAV memory: clear, then multiple-SET strings -----------------
            obj.sendControl(sprintf('WAV-%s CLR', g));
            cmds = strsplit(sprintf(['WAV-' g ' %04X %.6f;'], [0:N-1; y]), ';');
            cmds = cmds(1:N);
            t0 = tic;
            obj.sendMultipleSet(cmds);
            tXfer = toc(t0);

            % WAV writes are acknowledged before the size is updated (BASPI
            % sleeps 0.2 s here "because of firmware"); poll instead.
            pause(obj.ctrlWait);
            obj.pollControl(sprintf('WAV-%s MS?', g), @(v) v == N, 2, ...
                sprintf('WAV-%s holds a different number of points than written (%d)', g, N));

            % --- copy to AWG memory ----------------------------------------------
            obj.sendControl(sprintf('WAV-%s WRITE', g), max(obj.ctrlWait, obj.BUSYDELAY));
            obj.pollControl(sprintf('WAV-%s BUSY?', g), @(v) v == 0, 2 + N * 1e-4, ...
                sprintf('WAV-%s -> AWG-%s copy did not finish', g, g));
            msAWG = obj.controlQueryNum(sprintf('AWG-%s MS?', g));
            if msAWG ~= N
                error('baselDAC:awgSize', 'AWG-%s memory size is %d after WRITE, expected %d.', g, msAWG, N);
            end
            linCh = obj.controlQueryNum(sprintf('WAV-%s LINCH?', g));

            info = struct('awg', g, 'points', N, 'transferTime', tXfer, ...
                'linearizationChannel', linCh);
        end

        function baselDACAWGSetup(obj, awg, channel, opts)
            % BASELDACAWGSETUP  Assign an output channel and set the AWG timing.
            %
            %   baselDACAWGSetup(dac, 'A', 5, 'ClockPeriod', 20e-6, 'Cycles', 1, 'Trigger', 'disable')
            %
            %   channel        1-12 for AWG-A/B/E, 13-24 for AWG-C/D/F
            %   'ClockPeriod'  [s] per point, 10e-6 ... 4000, 1 us resolution (IIa:
            %                  one clock per AWG, no longer shared by A/B and C/D)
            %   'Cycles'       repetitions, 0 = infinite (default 1)
            %   'Trigger'      'disable' | 'start' | 'startstop' | 'step'
            %                  (rear "Trig In AWG-x"; 'step' = one point per edge)
            %
            %   Call after baselDACAWGUpload (the upload can change the clock).
            arguments
                obj
                awg (1,:) char
                channel (1,1) double {mustBeInteger, mustBePositive}
                opts.ClockPeriod (1,1) double {mustBePositive} = 10e-6
                opts.Cycles (1,1) double {mustBeInteger, mustBeNonnegative} = 1
                opts.Trigger (1,:) char {mustBeMember(opts.Trigger, {'disable','start','startstop','step'})} = 'disable'
            end

            g = obj.checkAWG(awg);
            obj.checkChannel(channel);
            boardCh = baselDAC.awgBoardChannels(g);
            if ~ismember(channel, boardCh)
                error('baselDAC:awgChannel', 'AWG-%s can only drive channels %d-%d.', ...
                    g, boardCh(1), boardCh(end));
            end
            if obj.controlQueryNum(sprintf('AWG-%s S?', g)) ~= 0
                error('baselDAC:awgRunning', 'AWG-%s is running. Stop it first.', g);
            end
            obj.assertWritable(channel);

            cpUs = round(opts.ClockPeriod * 1e6);
            if cpUs < 10 || cpUs > 4e9
                error('baselDAC:awgClock', 'Clock period must be 10e-6 ... 4000 s (got %g s).', opts.ClockPeriod);
            end
            if abs(cpUs * 1e-6 - opts.ClockPeriod) > 1e-9
                warning('baselDAC:awgClockRounded', 'Clock period rounded to %d us.', cpUs);
            end

            obj.sendControl(sprintf('AWG-%s CH %d', g, channel));
            if obj.controlQueryNum(sprintf('AWG-%s AVA?', g)) ~= 1
                error('baselDAC:awgChannel', 'Channel %d is not available for AWG-%s (used by a RAMP/AWG).', channel, g);
            end
            obj.sendControl(sprintf('AWG-%s CP %d', g, cpUs));
            obj.sendControl(sprintf('AWG-%s CS %d', g, opts.Cycles));
            obj.sendControl(sprintf('AWG-%s TM %d', g, baselDAC.triggerModeCode(opts.Trigger)));

            cpBack = obj.controlQueryNum(sprintf('AWG-%s CP?', g));
            if cpBack ~= cpUs
                error('baselDAC:awgClock', 'AWG-%s clock period reads %d us, expected %d us.', g, cpBack, cpUs);
            end
        end

        function baselDACAWGStart(obj, awg)
            % BASELDACAWGSTART  Start an AWG ('A'...'F'), or a board group 'AB',
            %   'ABE', 'CD', 'CDF' for a synchronous start (all must be idle and
            %   configured). 'ALL' is deliberately not offered: it would also
            %   start AWGs that were never set up, on whatever channel they hold.
            g = upper(strtrim(char(awg)));
            if ~any(strcmp(g, {'AB','ABE','CD','CDF'}))
                g = obj.checkAWG(g);
                ch = obj.controlQueryNum(sprintf('AWG-%s CH?', g));
                if ch >= 1 && ch <= obj.numChannels && ~strcmp(obj.channelStatus{ch}, 'ON')
                    warning('baselDAC:awgChannelOff', 'AWG-%s drives channel %d, which is OFF.', g, ch);
                end
            end
            obj.sendControl(sprintf('AWG-%s START', g));
            obj.queryModes();
        end

        function baselDACAWGStop(obj, awg)
            % BASELDACAWGSTOP  Stop an AWG ('A'...'F', 'AB', 'CD' or 'ALL').
            if nargin < 2 || isempty(awg), awg = 'ALL'; end
            g = upper(strtrim(char(awg)));
            if ~any(strcmp(g, {'AB','ABE','CD','CDF','ALL'}))
                g = obj.checkAWG(g);
            end
            obj.sendControl(sprintf('AWG-%s STOP', g));
            obj.queryModes();
            obj.queryVoltages();
        end

        function st = baselDACAWGState(obj, awg)
            % BASELDACAWGSTATE  .running .cyclesDone .period [s] .channel .points
            g = obj.checkAWG(awg);
            st.running    = obj.controlQueryNum(sprintf('AWG-%s S?', g)) == 1;
            st.cyclesDone = obj.controlQueryNum(sprintf('AWG-%s CD?', g));
            st.period     = obj.controlQueryNum(sprintf('AWG-%s DP?', g));
            st.channel    = obj.controlQueryNum(sprintf('AWG-%s CH?', g));
            st.points     = obj.controlQueryNum(sprintf('AWG-%s MS?', g));
        end

        function baselDACAWGWait(obj, awg, timeout)
            % BASELDACAWGWAIT  Block until the AWG is idle (finite Cycles only).
            arguments
                obj
                awg (1,:) char
                timeout (1,1) double {mustBePositive} = 60
            end
            g = obj.checkAWG(awg);
            obj.pollControl(sprintf('AWG-%s S?', g), @(v) v == 0, timeout, ...
                sprintf('AWG-%s still running', g), 0.05);
            obj.queryModes();
            obj.queryVoltages();
        end

        function y = baselDACAWGRead(obj, awg)
            % BASELDACAWGREAD  Read WAV-x back [V] in blocks of 1000 (BLK?).
            %   WAV memory = the waveform as uploaded, before polynomial and
            %   linearization were applied on the way to the AWG memory.
            g = obj.checkAWG(awg);
            N = obj.controlQueryNum(sprintf('WAV-%s MS?', g));
            y = nan(1, N);
            for a = 0:1000:N-1
                vals = str2double(baselDAC.splitList(obj.rawQuery(sprintf('WAV-%s %04X BLK?', g, a))));
                n = min(numel(vals), N - a);
                y(a+1:a+n) = vals(1:n);
            end
        end

        % ================================================================
        %  FAST 2D SCAN (STEP generator = x, AWG = y, both hardware-timed)
        % ================================================================
        function s = baselDACFast2DSetup(obj, xChannel, xRange, nX, yChannel, yRange, nY, dwell, opts)
            % BASELDACFAST2DSETUP  Configure a hardware-timed 2D scan.
            %
            %   s = baselDACFast2DSetup(dac, xCh, [x0 x1], nX, yCh, [y0 y1], nY, dwell, ...)
            %
            %   y (fast): AWG-g plays nY levels linspace(y0, y1, nY), 'dwell'
            %             seconds each (10 us ... , 1 us resolution), once per line.
            %   x (slow): STEP generator RMP-g steps after every line. The scan
            %             records nX lines at x = x0 + k*(x1 - x0)/nX, k = 0...nX-1,
            %             then steps to x1 and stops - the outputs never leave
            %             [x0, x1]; x1 itself carries no line (manual: "x levels - 1"
            %             lines). nX >= 10.
            %
            %   Options
            %     'Generator'     'auto' (A for y on 1-12, C for 13-24) | 'A'...'D'
            %     'Trigger'       'none'     scan runs by itself after baselDACFast2DStart
            %                     'start'    first rising edge on Trig In AWG-g starts it
            %                     'line'     every line waits for a rising edge (DAQ = master)
            %                     'software' every line started by baselDACFast2DNextLine
            %     'AdaptiveShift' [V per line] y offset added after every x step
            %                     (reload + polynomial a0; slower: +45 us per point)
            %     'ReturnToStart' append one point at y0 (default true) so y rests at
            %                     y0 between lines
            %     'PreRampRate'   [V/s] rate for moving x and y to their start
            %                     values before the scan (default 1, Inf = step)
            %
            %   x and y must be ON. HBW is recommended for both (LBW = 100 Hz,
            %   tau = 1.6 ms); bandwidth is not changed here because that would
            %   switch the gates OFF.
            %
            %   DAQ synchronisation (rear D-SUB "L-DAC/H-DAC Digital I/O"):
            %     line trigger   Sync Out AWG-g  (rising edge at line start)
            %     point trigger  CLK Out AWG-g   (IIa only: 5 us pulse per AWG point; the
            %                    output settles ~5 us after its rising edge). With
            %                    'ReturnToStart' there are nY+1 pulses per line.
            %   BASPI's QCoDeS "point out" mode (rectangle on AWG-C + cable) is not
            %   needed on the IIa.
            arguments
                obj
                xChannel (1,1) double {mustBeInteger, mustBePositive}
                xRange   (1,2) double {mustBeFinite}
                nX       (1,1) double {mustBeInteger, mustBePositive}
                yChannel (1,1) double {mustBeInteger, mustBePositive}
                yRange   (1,2) double {mustBeFinite}
                nY       (1,1) double {mustBeInteger, mustBePositive}
                dwell    (1,1) double {mustBePositive}
                opts.Generator     (1,:) char = 'auto'
                opts.Trigger       (1,:) char {mustBeMember(opts.Trigger, {'none','start','line','software'})} = 'none'
                opts.AdaptiveShift (1,1) double {mustBeFinite} = 0
                opts.ReturnToStart (1,1) logical = true
                opts.PreRampRate   (1,1) double {mustBePositive} = 1
            end

            % ---------- validation (nothing sent yet) ----------------------------
            obj.checkChannel([xChannel yChannel]);
            if xChannel == yChannel
                error('baselDAC:scan2D', 'x and y must be different channels.');
            end
            if any(abs([xRange yRange]) > obj.VLIM)
                error('baselDAC:vRange', 'x and y ranges must be within +/-10 V.');
            end
            if xRange(1) == xRange(2)
                error('baselDAC:scan2D', 'x start and stop must differ.');
            end
            if nX < 10
                error('baselDAC:scan2D', 'nX must be >= 10 (STEP generator: RAMP time >= 0.05 s).');
            end
            if nY < 2
                error('baselDAC:scan2D', 'nY must be >= 2.');
            end

            if strcmpi(opts.Generator, 'auto')
                if yChannel <= 12, g = 'A'; else, g = 'C'; end
            else
                g = upper(opts.Generator);
                if ~any(strcmp(g, {'A','B','C','D'}))
                    error('baselDAC:scan2D', 'Generator must be A, B, C or D (STEP generator + AWG pair).');
                end
            end
            g = obj.checkAWG(g);
            boardCh = baselDAC.awgBoardChannels(g);
            if ~ismember(yChannel, boardCh)
                error('baselDAC:scan2D', 'AWG-%s can only drive y on channels %d-%d.', ...
                    g, boardCh(1), boardCh(end));
            end

            cpUs = round(dwell * 1e6);
            if cpUs < 10
                error('baselDAC:scan2D', 'dwell must be >= 10 us (AWG clock).');
            end
            if abs(cpUs * 1e-6 - dwell) > 1e-9
                warning('baselDAC:awgClockRounded', 'dwell rounded to %d us.', cpUs);
            end
            yAxis = linspace(yRange(1), yRange(2), nY);
            wave  = yAxis;
            if opts.ReturnToStart
                wave(end+1) = yRange(1);
            end
            nPts  = numel(wave);
            if nPts > obj.MAXAWGPOINTS
                error('baselDAC:scan2D', 'nY too large: %d AWG points > %d.', nPts, obj.MAXAWGPOINTS);
            end
            tLine    = nPts * cpUs * 1e-6;                              % [s]
            autoLine = any(strcmp(opts.Trigger, {'none','start'}));
            if autoLine && tLine < obj.MINAUTOSTARTLINE
                error('baselDAC:scan2D', ...
                    ['A line lasts %.2f ms; auto-start needs >= %.0f ms (manual 8.3.1). ' ...
                     'Increase nY or dwell, or use ''Trigger'',''line''/''software''.'], ...
                    tLine*1e3, obj.MINAUTOSTARTLINE*1e3);
            end
            adaptive = opts.AdaptiveShift ~= 0;
            if adaptive
                yExtreme = [min(yRange) max(yRange)] + [min(0, opts.AdaptiveShift) max(0, opts.AdaptiveShift)] * (nX - 1);
                if any(abs(yExtreme) > obj.VLIM)
                    warning('baselDAC:scan2DClip', 'With the adaptive shift y reaches %s V and will clip at +/-10 V.', ...
                        mat2str(yExtreme, 4));
                end
            end

            % ---------- resources and channel state ------------------------------
            if obj.controlQueryNum(sprintf('AWG-%s S?', g)) ~= 0 || ...
                    obj.controlQueryNum(sprintf('RMP-%s S?', g)) ~= 0
                error('baselDAC:scan2DBusy', 'AWG-%s or RMP-%s is running. Use baselDACFast2DStop first.', g, g);
            end
            obj.queryModes();
            obj.queryStatuses();
            obj.queryBandwidths();
            obj.assertWritable([xChannel yChannel]);
            off = [xChannel yChannel];
            off = off(~strcmp(obj.channelStatus(off), 'ON'));
            if ~isempty(off)
                error('baselDAC:scan2D', 'Channel(s) %s are OFF. Switch them ON (at the start voltage) first.', mat2str(off));
            end
            if strcmp(obj.channelBW{yChannel}, 'LBW') && cpUs * 1e-6 < 8e-3
                warning('baselDAC:scan2DBandwidth', ...
                    'y channel %d is in LBW (100 Hz, tau 1.6 ms) but the dwell is %g us: the staircase will be smoothed.', ...
                    yChannel, cpUs);
            end
            if strcmp(obj.channelBW{xChannel}, 'LBW')
                warning('baselDAC:scan2DBandwidth', ...
                    'x channel %d is in LBW: after each step it settles with tau 1.6 ms, the next line starts ~5 ms later.', ...
                    xChannel);
            end

            % ---------- disarm: nothing may start the AWG while we configure -----
            obj.sendControl(sprintf('AWG-%s TM 0', g));
            obj.sendControl(sprintf('AWG-%s AS 0', g));
            obj.sendControl(sprintf('AWG-%s RLD 0', g));
            obj.sendControl(sprintf('AWG-%s AP 0', g));

            % ---------- move x and y to their start values -----------------------
            obj.rampAtRate([xChannel yChannel], [xRange(1) yRange(1)], opts.PreRampRate);

            try
                % ---------- x axis: STEP generator -----------------------------------
                obj.sendControl(sprintf('RMP-%s STEP 1', g));
                obj.sendControl(sprintf('RMP-%s RS 0', g));
                obj.sendControl(sprintf('RMP-%s CS 1', g));                 % manual 8.3: one cycle
                obj.sendControl(sprintf('RMP-%s CH %d', g, xChannel));
                if obj.controlQueryNum(sprintf('RMP-%s AVA?', g)) ~= 1
                    error('baselDAC:scan2D', 'x channel %d is not available for RMP-%s.', xChannel, g);
                end
                stepConv = obj.stepIncrementConvention(g, xRange(1));
                stExpected = nX - stepConv;                                 % increments = ST + stepConv
                obj.sendControl(sprintf('RMP-%s STAV %.6f', g, xRange(1)));
                obj.sendControl(sprintf('RMP-%s STOV %.6f', g, xRange(2)));
                obj.sendControl(sprintf('RMP-%s RT %.3f', g, obj.RAMPTICK * stExpected));
                stBack  = obj.controlQueryNum(sprintf('RMP-%s ST?', g));
                ssvBack = obj.controlQueryNum(sprintf('RMP-%s SSV?', g));
                dx = diff(xRange) / nX;
                if stBack ~= stExpected || abs(ssvBack - dx) > max(2e-6, 1e-3 * abs(dx))
                    error('baselDAC:scan2DVerify', ...
                        'RMP-%s reads ST = %d, SSV = %g V; expected ST = %d, SSV = %g V.', ...
                        g, stBack, ssvBack, stExpected, dx);
                end

                % ---------- y axis: AWG ------------------------------------------------
                up = baselDACAWGUpload(obj, g, wave);
                if up.linearizationChannel ~= 0 && up.linearizationChannel ~= yChannel
                    warning('baselDAC:scan2DLin', ...
                        'WAV-%s is registered for the linearization of channel %d, not of y channel %d.', ...
                        g, up.linearizationChannel, yChannel);
                end
                baselDACAWGSetup(obj, g, yChannel, 'ClockPeriod', cpUs * 1e-6, 'Cycles', 1, 'Trigger', 'disable');

                % ---------- 2D-scan controls (manual 8.3) ------------------------------
                obj.sendControl(sprintf('AWG-%s AS %d', g, autoLine));
                if adaptive
                    obj.sendSet(sprintf('POLY-%s 0 1', g));                 % identity; a0 = shift * steps done
                    obj.sendControl(sprintf('AWG-%s RLD 1', g));
                    obj.sendControl(sprintf('AWG-%s AP 1', g));
                end
                obj.sendControl(sprintf('AWG-%s SHIV %.6f', g, opts.AdaptiveShift));

                dpBack = obj.controlQueryNum(sprintf('AWG-%s DP?', g));
                if abs(dpBack - tLine) > max(1e-6, 1e-4 * tLine)
                    error('baselDAC:scan2DVerify', 'AWG-%s period reads %g s, expected %g s.', g, dpBack, tLine);
                end
            catch ME
                % never leave RMP-g in STEP mode: the next AWG-g start would run it
                try, obj.releaseScanGenerators(g); catch, end
                rethrow(ME);
            end

            % ---------- timing estimates (Commander description 5.6) --------------
            reloadTD = adaptive * nPts * obj.RELOADPERPOINT;            % [s]
            perLine  = tLine + obj.STEPDELAY + obj.AUTOSTARTDELAY + reloadTD;
            if adaptive
                minRetrigger = tLine + reloadTD + obj.AUTOSTARTDELAY + 10e-3;
            else
                minRetrigger = tLine + 15e-3;
            end

            pins = baselDAC.awgPins(g);
            s = struct( ...
                'generator', g, 'xChannel', xChannel, 'yChannel', yChannel, ...
                'xRange', xRange, 'yRange', yRange, 'nLines', nX, 'nY', nY, ...
                'xAxis', xRange(1) + (0:nX-1) * dx, 'yAxis', yAxis, ...
                'yOffset', opts.AdaptiveShift * (0:nX-1), ...
                'dwell', cpUs * 1e-6, 'awgPoints', nPts, 'pointTriggersPerLine', nPts, 'lineTime', tLine, ...
                'trigger', opts.Trigger, 'adaptiveShift', opts.AdaptiveShift, ...
                'adaptive', adaptive, 'minRetrigger', minRetrigger, ...
                'estDuration', nX * perLine, ...
                'lineTriggerOut',  sprintf('Sync Out AWG-%s (%s D-SUB pin %d)', g, pins.connector, pins.syncOut), ...
                'pointTriggerOut', sprintf('CLK Out AWG-%s (%s D-SUB pin %d)', g, pins.connector, pins.clkOut), ...
                'triggerIn',       sprintf('Trig In AWG-%s (%s D-SUB pin %d / BNC)', g, pins.connector, pins.trigIn), ...
                'upload', up, 'started', false, 'finished', false, ...
                'linesStarted', 0, 'tStart', [], 'tLastStart', []);
            obj.scan = s;
            obj.printScanSummary();
        end

        function baselDACFast2DStart(obj)
            % BASELDACFAST2DSTART  Start ('none') or arm ('start'/'line') the
            %   scan configured by baselDACFast2DSetup. For 'software' this
            %   starts the first line (same as baselDACFast2DNextLine).
            s = obj.requireScan();
            g = s.generator;
            if s.started && ~s.finished
                error('baselDAC:scan2D', 'The scan is already running. baselDACFast2DStop first.');
            end
            if s.finished
                error('baselDAC:scan2D', 'This scan has finished. Run baselDACFast2DSetup again.');
            end
            obj.queryStatuses();
            if ~all(strcmp(obj.channelStatus([s.xChannel s.yChannel]), 'ON'))
                error('baselDAC:scan2D', 'x or y channel has been switched OFF since setup.');
            end
            if obj.controlQueryNum(sprintf('AWG-%s S?', g)) ~= 0 || ...
                    obj.controlQueryNum(sprintf('RMP-%s S?', g)) ~= 0
                error('baselDAC:scan2DBusy', 'AWG-%s or RMP-%s is not idle.', g, g);
            end

            switch s.trigger
                case 'software'
                    baselDACFast2DNextLine(obj, 'Wait', false);
                    return
                case 'none'
                    obj.sendControl(sprintf('AWG-%s START', g), 0);
                    fprintf('Fast 2D scan running, ~%.1f s.\n', s.estDuration);
                case 'start'
                    obj.sendControl(sprintf('AWG-%s TM 1', g), 0);
                    fprintf('Armed: the scan starts on the next rising edge at %s.\n', s.triggerIn);
                case 'line'
                    obj.sendControl(sprintf('AWG-%s TM 1', g), 0);
                    fprintf(['Armed: each of the %d lines starts on a rising edge at %s\n' ...
                             '(minimum spacing %.1f ms).\n'], s.nLines, s.triggerIn, s.minRetrigger*1e3);
            end
            obj.scan.started = true;
            obj.scan.tStart  = tic;
        end

        function k = baselDACFast2DNextLine(obj, opts)
            % BASELDACFAST2DNEXTLINE  Start the next line of a 'software' scan.
            %   k = baselDACFast2DNextLine(dac)                 % returns line number
            %   Waits until the previous line is done and the x step applied
            %   (STEP generator in Hold), respects the minimum retrigger time,
            %   starts the AWG and, with 'Wait' (default), blocks until the line
            %   has been played. Measure your DAQ between calls. If the LAST
            %   line is started with 'Wait', false, call baselDACFast2DWait
            %   afterwards: it returns RMP/AWG to normal mode (see finishScan).
            arguments
                obj
                opts.Wait    (1,1) logical = true
                opts.Timeout (1,1) double {mustBePositive} = 5
            end
            s = obj.requireScan();
            g = s.generator;
            if ~strcmp(s.trigger, 'software')
                error('baselDAC:scan2D', 'NextLine is only for scans set up with ''Trigger'',''software''.');
            end
            if s.linesStarted >= s.nLines
                error('baselDAC:scan2D', ...
                    ['All %d lines have been played. Another AWG start would restart the ' ...
                     'scan from x start (manual) - run baselDACFast2DSetup again.'], s.nLines);
            end
            if s.linesStarted > 0
                t0 = tic;
                while true
                    as = obj.controlQueryNum(sprintf('AWG-%s S?', g));
                    rs = obj.controlQueryNum(sprintf('RMP-%s S?', g));
                    if as == 0 && rs == 3, break; end                   % x step applied, waiting
                    if toc(t0) > opts.Timeout + s.lineTime
                        error('baselDAC:scan2D', 'Line %d: AWG state %d, RMP state %d (expected 0 / 3 = hold).', ...
                            s.linesStarted, as, rs);
                    end
                end
                if s.adaptive
                    obj.pollControl(sprintf('WAV-%s BUSY?', g), @(v) v == 0, opts.Timeout, ...
                        sprintf('WAV-%s reload did not finish', g));
                end
                dt = toc(s.tLastStart);
                if dt < s.minRetrigger
                    pause(s.minRetrigger - dt);
                end
            end

            obj.sendControl(sprintf('AWG-%s START', g), 0);
            obj.scan.linesStarted = s.linesStarted + 1;
            obj.scan.tLastStart   = tic;
            if ~s.started
                obj.scan.started = true;
                obj.scan.tStart  = obj.scan.tLastStart;
            end
            k = obj.scan.linesStarted;

            if opts.Wait
                pause(s.lineTime);
                obj.pollControl(sprintf('AWG-%s S?', g), @(v) v == 0, opts.Timeout, ...
                    sprintf('AWG-%s still playing line %d', g, k));
                if k == s.nLines
                    obj.finishScan();
                end
            end
        end

        function r = baselDACFast2DWait(obj, opts)
            % BASELDACFAST2DWAIT  Block until a 'none'/'start'/'line' scan is done
            %   (or, for 'software', until its last line - started with
            %   'Wait', false - has been played).
            %   Polls gently (the manual warns that many remote commands can
            %   interrupt an auto-start scan). Disarms the trigger input at the
            %   end, because an AWG start while the STEP generator is idle
            %   restarts the scan.
            %   r: .elapsed [s] .xFinal .yFinal [V]
            arguments
                obj
                opts.Timeout (1,1) double = NaN
                opts.Poll    (1,1) double = NaN
            end
            s = obj.requireScan();
            g = s.generator;
            if strcmp(s.trigger, 'software')
                % only finishes a software scan whose last line was started
                % with 'Wait', false (releases RMP/AWG, see finishScan)
                if s.linesStarted < s.nLines
                    error('baselDAC:scan2D', ...
                        'Software-triggered scan: start the remaining %d line(s) with baselDACFast2DNextLine.', ...
                        s.nLines - s.linesStarted);
                end
                if ~s.finished
                    obj.pollControl(sprintf('AWG-%s S?', g), @(v) v == 0, 5 + s.lineTime, ...
                        sprintf('AWG-%s still playing the last line', g));
                    obj.finishScan();
                end
                r.elapsed = toc(s.tStart);
                r.xFinal  = obj.channelVoltages(s.xChannel);
                r.yFinal  = obj.channelVoltages(s.yChannel);
                return
            end
            if ~s.started
                error('baselDAC:scan2D', 'Call baselDACFast2DStart first.');
            end
            if isnan(opts.Timeout)
                if strcmp(s.trigger, 'none'), opts.Timeout = 2 * s.estDuration + 5; else, opts.Timeout = Inf; end
            end
            if isnan(opts.Poll)
                opts.Poll = max(0.05, min(0.25, s.lineTime));
            end

            t0 = tic;
            seenActive = false;     % RMP or AWG observed running
            seenReset  = false;     % RMP cycles-done observed at 0 (reset by the start)
            disarmed = false;
            while true
                rs = obj.controlQueryNum(sprintf('RMP-%s S?', g));
                as = obj.controlQueryNum(sprintf('AWG-%s S?', g));
                nCyc = obj.controlQueryNum(sprintf('RMP-%s CD?', g));
                if rs ~= 0 || as ~= 0
                    seenActive = true;
                end
                if nCyc == 0
                    seenReset = true;
                end
                if seenActive && strcmp(s.trigger, 'start') && ~disarmed
                    obj.sendControl(sprintf('AWG-%s TM 0', g), 0);       % one edge was enough
                    disarmed = true;
                end
                timeFallback = strcmp(s.trigger, 'none') && toc(s.tStart) >= s.estDuration;
                % done = idle with a completed cycle that belongs to THIS scan
                if rs == 0 && as == 0 && nCyc >= 1 && (seenActive || seenReset || timeFallback)
                    break
                end
                if toc(t0) > opts.Timeout
                    error('baselDAC:scan2DTimeout', ...
                        'Scan not finished after %.1f s (RMP state %d, AWG state %d, cycles done %d).', ...
                        opts.Timeout, rs, as, nCyc);
                end
                pause(opts.Poll);
            end
            obj.finishScan();
            r.elapsed = toc(s.tStart);
            r.xFinal  = obj.channelVoltages(s.xChannel);
            r.yFinal  = obj.channelVoltages(s.yChannel);
        end

        function baselDACFast2DStop(obj)
            % BASELDACFAST2DSTOP  Abort the scan; outputs keep their last values.
            s = obj.requireScan();
            g = s.generator;
            obj.sendControl(sprintf('AWG-%s TM 0', g));
            obj.sendControl(sprintf('AWG-%s STOP', g));
            obj.sendControl(sprintf('RMP-%s STOP', g));
            obj.waitForIdleModes([s.xChannel s.yChannel], 5);
            obj.finishScan();
            fprintf('Scan stopped: x (CH %d) = %+.6f V, y (CH %d) = %+.6f V.\n', ...
                s.xChannel, obj.channelVoltages(s.xChannel), s.yChannel, obj.channelVoltages(s.yChannel));
        end

        % ================================================================
        %  TEST / DIAGNOSTICS
        % ================================================================
        function baselDACTestVolts(obj)
            % Set every channel to channel_number * 0.01 V (one multiple-SET).
            ch = 1:obj.numChannels;
            baselDACSetVoltage(obj, ch, ch * 0.01);
        end

        function pass = baselDACTest(obj, opts)
            % BASELDACTEST  Walk every channel to channel_number * 0.1 V and
            %   verify the readback, in the spirit of sigDACTest.
            %
            %   *** THIS DRIVES REAL VOLTAGES ONTO THE OUTPUTS ***
            %   Channel 24 reaches +2.4 V. Disconnect the DAC from the sample
            %   or fridge wiring before running it. The method asks for
            %   confirmation unless you pass 'Confirm', false.
            %
            %   Options:
            %     'Voltage'   per-channel step, default 0.1 V
            %     'Channels'  which channels to test, default all
            %     'Tolerance' readback tolerance [V], default 1e-5
            %     'TestRamp'  also exercise a hardware ramp, default false
            %     'Restore'   restore the pre-test state afterwards, default true
            %     'Confirm'   prompt before driving outputs, default true

            arguments
                obj
                opts.Voltage   (1,1) double = 0.1
                opts.Channels  double = []
                opts.Tolerance (1,1) double = 1e-5
                opts.TestRamp  (1,1) logical = false
                opts.Restore   (1,1) logical = true
                opts.Confirm   (1,1) logical = true
            end

            if isempty(opts.Channels)
                chans = 1:obj.numChannels;
            else
                chans = opts.Channels(:).';
                obj.checkChannel(chans);
            end

            vTargets = chans * opts.Voltage;
            if any(abs(vTargets) > obj.VLIM)
                error('baselDAC:testRange', ...
                    'Test would exceed +/-10 V on channel %d. Reduce ''Voltage''.', ...
                    chans(find(abs(vTargets) > obj.VLIM, 1)));
            end

            if opts.Confirm
                fprintf(['\nThis test will switch channels ON and drive up to %+.3f V.\n' ...
                         'Make sure the outputs are disconnected from the sample.\n'], ...
                         max(abs(vTargets)));
                go = input('Proceed? (y/n) ', 's');
                if ~strcmpi(strtrim(go), 'y')
                    fprintf('Test aborted.\n');
                    pass = false;
                    return
                end
            end

            % --- record the state we are about to disturb ----------------
            baselDACGetConfig(obj);
            v0      = obj.channelVoltages;
            status0 = obj.channelStatus;

            results = struct('name', {}, 'pass', {}, 'detail', {});
            addResult = @(n, p, d) struct('name', n, 'pass', p, 'detail', d);

            fprintf('\n=== baselDAC self-test: %s ===\n', obj.name);

            % --- 1. conversion arithmetic (no hardware involved) ---------
            [ok, detail] = baselDAC.conversionTest();
            results(end+1) = addResult('Voltage/HEX conversion', ok, detail);

            % --- 2. communication ---------------------------------------
            try
                idn = obj.rawQueryMultiline('IDN?');
                results(end+1) = addResult('IDN? handshake', ~isempty(idn), baselDAC.firstLine(idn));
            catch ME
                results(end+1) = addResult('IDN? handshake', false, ME.message);
                obj.reportResults(results);
                pass = false;
                return
            end

            % --- 3. device health ---------------------------------------
            try
                health = obj.rawQueryMultiline('HEALTH?');
                bad = contains(health, 'FAIL', 'IgnoreCase', true) || ...
                      contains(health, 'ERR',  'IgnoreCase', true);
                results(end+1) = addResult('HEALTH? report', ~bad, ...
                    regexprep(health, '\s*\n\s*', ' | '));
            catch ME
                results(end+1) = addResult('HEALTH? report', false, ME.message);
            end

            % --- 4. per-channel set and readback ------------------------
            fprintf('\nRamping %d channels to (channel * %.3f) V...\n', ...
                numel(chans), opts.Voltage);
            baselDACSetVoltage(obj, chans, 0);
            baselDACSetStatus(obj, chans, 'ON');

            errsV  = zeros(1, numel(chans));
            chanOK = false(1, numel(chans));
            for k = 1:numel(chans)
                ch = chans(k);
                baselDACRampVoltage(obj, ch, vTargets(k), 10);
                vRead     = baselDACQueryVoltage(obj, ch);
                errsV(k)  = vRead - vTargets(k);
                chanOK(k) = abs(errsV(k)) <= opts.Tolerance;
                if chanOK(k), tag = 'ok'; else, tag = '<-- FAIL'; end
                fprintf('  CH %2d: set %+8.6f V, read %+8.6f V, err %+9.2e V   %s\n', ...
                    ch, vTargets(k), vRead, errsV(k), tag);
            end
            results(end+1) = addResult('Per-channel set/readback', all(chanOK), ...
                sprintf('%d/%d channels within %.1e V (max err %.2e V)', ...
                sum(chanOK), numel(chans), opts.Tolerance, max(abs(errsV))));

            % --- 5. multiple-SET throughput -----------------------------
            try
                t0 = tic;
                baselDACSetVoltage(obj, chans, zeros(1, numel(chans)));
                dt = toc(t0);
                vAll  = baselDACGetConfig(obj);
                allOK = all(abs(vAll(chans)) <= opts.Tolerance);
                results(end+1) = addResult('Multiple-SET (all channels to 0 V)', allOK, ...
                    sprintf('%.1f ms for %d channels over %s', ...
                    dt*1e3, numel(chans), obj.connectionType));
            catch ME
                results(end+1) = addResult('Multiple-SET', false, ME.message);
            end

            % --- 6. optional hardware ramp ------------------------------
            if opts.TestRamp
                ch = chans(1);
                try
                    t0 = tic;
                    baselDACRamp(obj, ch, 1.0, 1.0, 'Generator', 'A');
                    dt = toc(t0);
                    vRead = baselDACQueryVoltage(obj, ch);
                    rampOK = abs(vRead - 1.0) <= 1e-3;
                    results(end+1) = addResult('Hardware ramp RMP-A', rampOK, ...
                        sprintf('CH %d to +1 V in %.2f s (requested 1.0 s), read %+.6f V', ...
                        ch, dt, vRead));
                    baselDACRamp(obj, ch, 0, 1.0, 'Generator', 'A');
                catch ME
                    results(end+1) = addResult('Hardware ramp RMP-A', false, ME.message);
                end
            end

            % --- 7. restore ---------------------------------------------
            if opts.Restore
                vBack = v0(chans);
                vBack(~isfinite(vBack)) = 0;
                baselDACRampVoltage(obj, chans, vBack, 20);
                for k = 1:numel(chans)
                    if strcmpi(status0{chans(k)}, 'OFF')
                        baselDACSetStatus(obj, chans(k), 'OFF');
                    end
                end
                fprintf('\nPre-test voltages and channel status restored.\n');
            else
                fprintf('\nOutputs left at 0 V and switched ON.\n');
            end

            pass = obj.reportResults(results);
        end

        % ================================================================
        %  DEVICE INFORMATION
        % ================================================================
        function info = baselDACHealth(obj)
            % BASELDACHEALTH  Temperatures, CPU load and power supply status.
            info = obj.rawQueryMultiline('HEALTH?');
            if nargout == 0, disp(info); clear info; end
        end

        function info = baselDACInfo(obj, what)
            % BASELDACINFO  Query an information string.
            %   what - 'IDN' (default), 'SOFT', 'HARD', 'IP', 'SERIAL', 'CONTACT'
            if nargin < 2 || isempty(what), what = 'IDN'; end
            info = obj.rawQueryMultiline([upper(what) '?']);
            if nargout == 0, disp(info); clear info; end
        end

        % ================================================================
        %  LOW-LEVEL COMMUNICATION (public for advanced use)
        % ================================================================
        function resp = rawQuery(obj, cmd)
            % RAWQUERY  Send an arbitrary command and return one response line.
            cmd = char(cmd);
            obj.requireLink();
            obj.ioFlushInput();
            obj.logCommand(cmd);
            obj.noteConfigWrite(cmd);
            if obj.verbose, fprintf('>> %s\n', cmd); end
            try
                obj.ioWriteLine(cmd);
                resp = obj.ioReadLine();
            catch ME
                error('baselDAC:linkError', ...
                    'Communication with %s failed on "%s": %s\nIf the link dropped, call baselDACReconnect(%s).', ...
                    obj.comPort, cmd, ME.message, obj.name);
            end
            if isempty(resp) || any(ismissing(resp)) || strlength(resp) == 0
                error('baselDAC:timeout', ...
                    'No response to "%s". Check baud rate / cabling / terminators, or call baselDACReconnect.', cmd);
            end
            resp = strtrim(char(resp));
            if obj.verbose, fprintf('<< %s\n', resp); end
            if strcmp(resp, '?')
                error('baselDAC:unknownCommand', 'Device did not understand "%s".', cmd);
            end
        end

        function txt = rawQueryMultiline(obj, cmd, opts)
            % RAWQUERYMULTILINE  For ?/HELP?/SOFT?/HARD?/IDN?/HEALTH?/IP? etc.,
            %   which answer with several lines. Reads raw bytes until the
            %   block ends with <CR><CR> (the terminator BASPI's Telnet driver
            %   waits for) followed by silence, or until the device has been
            %   quiet for 'QuietTime' after the last byte.
            arguments
                obj
                cmd
                opts.QuietTime (1,1) double {mustBePositive} = 0.15
                opts.Timeout   (1,1) double = NaN
            end
            cmd = char(cmd);
            obj.requireLink();
            if isnan(opts.Timeout), opts.Timeout = obj.ioGetTimeout(); end
            obj.ioFlushInput();
            obj.logCommand(cmd);
            if obj.verbose, fprintf('>> %s\n', cmd); end
            obj.ioWriteLine(cmd);

            CR = char(13);
            buf = '';
            got = false;
            t0 = tic;
            tLast = tic;
            while toc(t0) < opts.Timeout
                n = obj.ioBytesAvailable();
                if n > 0
                    chunk = obj.ioReadChars(n);
                    buf = [buf, char(chunk(:).')]; %#ok<AGROW>
                    got = true;
                    tLast = tic;
                    if endsWith(regexprep(buf, '\n+$', ''), [CR CR]) || ...
                            endsWith(buf, [CR newline CR newline])         % IIa: empty last line
                        pause(0.03);
                        if obj.ioBytesAvailable() == 0
                            break
                        end
                    end
                elseif got && toc(tLast) > opts.QuietTime
                    break
                else
                    pause(0.005);
                end
            end
            lines = strtrim(regexp(buf, '\r\n|\r|\n', 'split'));
            lines = lines(~cellfun(@isempty, lines));
            txt = strjoin(lines, newline);
            if obj.verbose, fprintf('<< %s\n', strrep(txt, newline, ' | ')); end
        end

        function sendSet(obj, cmd)
            % SENDSET  Send a single SET command and verify the error code.
            resp = obj.rawQuery(cmd);
            obj.checkErrorCodes(resp, cmd);
        end

        function sendControl(obj, cmd, waitAfter)
            % SENDCONTROL  Send a CONTROL write ("C " prefix added here).
            %   Spaced >= 10 ms from the previous CONTROL command (manual: at
            %   most ~100 Hz), then waits waitAfter (default ctrlWait = 0.2 s,
            %   the manual's recommendation) so the device can update its
            %   internal parameters.
            if nargin < 3, waitAfter = obj.ctrlWait; end
            obj.controlGap();
            resp = obj.rawQuery(['C ' cmd]);
            obj.checkErrorCodes(resp, ['C ' cmd]);
            if waitAfter > 0, pause(waitAfter); end
        end

        function resp = controlQuery(obj, q)
            % CONTROLQUERY  CONTROL query ("C " prefix added), no settle wait.
            obj.controlGap();
            resp = obj.rawQuery(['C ' q]);
        end

        function val = controlQueryNum(obj, q)
            % CONTROLQUERYNUM  Numeric CONTROL query.
            resp = obj.controlQuery(q);
            val = str2double(resp);
            if isnan(val)
                error('baselDAC:badReply', 'Unexpected reply "%s" to "C %s".', resp, q);
            end
        end

        function sendMultipleSet(obj, cmds)
            % SENDMULTIPLESET  Join SET commands with ';' and send them,
            %   up to 1000 per string, chunked to 125 characters on RS-232.
            if isempty(cmds), return; end

            if strcmp(obj.connectionType, 'serial')
                maxLen = obj.MAXSERIALCMD;
            else
                maxLen = Inf;
            end

            chunk = {};
            chunkLen = 0;
            for i = 1:numel(cmds)
                addLen = numel(cmds{i}) + ~isempty(chunk);   % +1 for ';'
                if ~isempty(chunk) && (chunkLen + addLen > maxLen || numel(chunk) >= obj.MAXMULTISET)
                    obj.flushChunk(chunk);
                    chunk = {}; chunkLen = 0;
                    addLen = numel(cmds{i});
                end
                chunk{end+1} = cmds{i}; %#ok<AGROW>
                chunkLen = chunkLen + addLen;
            end
            obj.flushChunk(chunk);
        end
    end

    % ====================================================================
    %  PRIVATE HELPERS
    % ====================================================================
    methods (Access = private)
        % ---------------------------- connection ----------------------------
        function key = linkKey(obj)
            key = sprintf('%s:%s', char(obj.connectionType), upper(char(obj.comPort)));
        end

        function openLink(obj)
            % Open the serial port / Telnet socket. A connection to the same
            % address still held by another baselDAC object in this MATLAB
            % session (typically after re-running "dac = baselDAC(...)") is
            % closed first - the DAC accepts only one Telnet client.
            key = obj.linkKey();
            old = connectionRegistry('get', key);
            if ~isempty(old)
                stillOpen = false;
                try
                    stillOpen = clientIsOpen(old.client);
                catch
                end
                if stillOpen
                    fprintf(['baselDAC: closing the connection to %s still held by an older ' ...
                             'baselDAC object in this MATLAB session.\n'], obj.comPort);
                    try
                        clientClose(old.client);
                    catch
                    end
                    pause(0.3);
                end
                connectionRegistry('remove', key);
            end

            obj.ioJava = false;
            obj.jOut = [];
            obj.jReader = [];
            switch obj.connectionType
                case 'serial'
                    % 8 data bits, 1 stop bit, no parity, XON/XOFF (manual 3.1)
                    obj.client = serialport(obj.comPort, obj.linkOpts.BaudRate, ...
                        'DataBits', 8, 'StopBits', 1, 'Parity', 'none', ...
                        'FlowControl', 'software', 'Timeout', obj.linkOpts.Timeout);
                    % device expects <LF> in, answers with <CR+LF>
                    configureTerminator(obj.client, "CR/LF", "LF");
                    obj.transport = 'serialport';
                case 'tcpip'
                    % Objects from before 'Transport' existed have no such field.
                    useJava = ~(isfield(obj.linkOpts, 'Transport') && ...
                        strcmp(obj.linkOpts.Transport, 'tcpclient'));
                    try
                        % Nagle off: every command is a few bytes followed by a read.
                        if useJava
                            try
                                obj.ioOpenJava();
                            catch MEj
                                % No JVM (e.g. R2026b+ without an OpenJDK): 'auto'
                                % falls back to tcpclient, an explicit 'java' fails.
                                if ~strcmp(MEj.identifier, 'baselDAC:noJava') || ...
                                        (isfield(obj.linkOpts, 'Transport') && strcmp(obj.linkOpts.Transport, 'java'))
                                    rethrow(MEj);
                                end
                                warning('baselDAC:noJava', '%s Using tcpclient (slower).', MEj.message);
                                useJava = false;
                            end
                        end
                        if ~useJava
                            obj.client = tcpclient(obj.comPort, obj.linkOpts.TcpPort, ...
                                'Timeout', obj.linkOpts.Timeout, ...
                                'ConnectTimeout', obj.linkOpts.ConnectTimeout, ...
                                'EnableTransferDelay', false);
                            obj.transport = 'tcpclient';
                        end
                    catch ME
                        error('baselDAC:noConnection', ...
                            ['Could not open a Telnet connection to %s:%d.\n' ...
                             '  - Only ONE Telnet client is accepted. Close Python/QCoDeS, PuTTY or the\n' ...
                             '    other MATLAB session using it, or select "Restart the device" ->\n' ...
                             '    "Restart Telnet now!" on the front panel (outputs are not affected).\n' ...
                             '  - Give the address without leading zeros: 192.168.0.5\n' ...
                             '  - The host NIC must be on the same subnet, e.g. static\n' ...
                             '    IP 192.168.0.1 with mask 255.255.255.0 (not DHCP).\n' ...
                             '  - Disable IPv6 on that adapter.\n' ...
                             '  - Use the LEFT Gigabit Ethernet socket on the DAC.\n' ...
                             '  - Check the address on the LCD under "TCP/IP Settings".\n' ...
                             'Original error: %s'], obj.comPort, obj.linkOpts.TcpPort, ME.message);
                    end
                    % Telnet commands end in <CR+LF> (manual 3.2); answers too.
                    % (ioWriteLine appends <CR+LF> on the Java socket.)
                    if ~useJava, configureTerminator(obj.client, "CR/LF"); end
            end
            [~, id] = fileparts(tempname);
            obj.linkId = id;
            connectionRegistry('set', key, struct('client', obj.client, 'owner', obj.linkId));
            pause(0.5);
            obj.ioFlushInput();
        end

        function closeLink(obj)
            % Close the socket / port explicitly and drop the registry entry.
            c = obj.client;
            obj.client = [];
            obj.jOut = [];
            obj.jReader = [];
            if ~isempty(obj.linkId)
                connectionRegistry('remove', obj.linkKey(), obj.linkId);
            end
            if ~isempty(c)
                try
                    if ~isjava(c) && isvalid(c), flush(c); end
                catch
                end
                try
                    clientClose(c);
                catch
                end
            end
        end

        function requireLink(obj)
            ok = false;
            try
                ok = obj.ioIsOpen();
            catch
            end
            if ~ok
                error('baselDAC:notConnected', ...
                    'Not connected to %s. Call baselDACReconnect(%s).', obj.comPort, obj.name);
            end
        end

        % ---------------- transport: all I/O on obj.client ----------------
        % ioJava true: obj.client is a java.net.Socket (jOut / jReader hold
        % its streams); otherwise a tcpclient or serialport, used as before.
        % Objects created before these properties existed hold a tcpclient
        % and have ioJava = false or [] (both false in 'if'), so they keep
        % using the tcpclient branch.

        function ioOpenJava(obj)
            % Connect a java.net.Socket to comPort:TcpPort (Nagle off). The
            % reader decodes ISO-8859-1, i.e. one char per byte (Telnet
            % negotiation bytes from the DAC are flushed after connecting).
            try
                s = java.net.Socket();
            catch ME
                error('baselDAC:noJava', 'Java is not available in this MATLAB session (%s).', ...
                    javaErrorText(ME));
            end
            try
                s.connect(java.net.InetSocketAddress(obj.comPort, obj.linkOpts.TcpPort), ...
                    int32(max(1, round(1000 * obj.linkOpts.ConnectTimeout))));
                s.setTcpNoDelay(true);
                s.setSoTimeout(int32(max(1, round(1000 * obj.linkOpts.Timeout))));
                out = s.getOutputStream();
                rdr = java.io.BufferedReader(java.io.InputStreamReader( ...
                    s.getInputStream(), 'ISO-8859-1'));
            catch ME
                try
                    s.close();
                catch
                end
                error('baselDAC:javaSocket', '%s', javaErrorText(ME));
            end
            obj.client    = s;
            obj.jOut      = out;
            obj.jReader   = rdr;
            obj.ioJava    = true;
            obj.transport = 'java';
        end

        function tf = ioIsOpen(obj)
            tf = ~isempty(obj.client) && clientIsOpen(obj.client);
        end

        function ioWriteLine(obj, cmd)
            % Send one command line: <CR+LF> on Telnet, the configured
            % terminator (<LF>) on serialport.
            if obj.ioJava
                try
                    obj.jOut.write(typecast([uint8(char(cmd)) uint8([13 10])], 'int8'));
                    obj.jOut.flush();
                catch ME
                    obj.ioJavaError(ME, 'write');
                end
            else
                writeline(obj.client, cmd);
            end
        end

        function resp = ioReadLine(obj)
            % One response line without its terminator, as a string; [] on
            % timeout (as readline returns). End of stream or a socket error
            % throws baselDAC:linkError.
            if obj.ioJava
                try
                    line = obj.jReader.readLine();
                catch ME
                    if contains(ME.message, 'SocketTimeout')
                        resp = [];
                        return
                    end
                    obj.ioJavaError(ME, 'read');
                end
                % MATLAB may hand back a java.lang.String object instead of a
                % char (seen on the lab PC, Dec 2026): convert explicitly.
                % Java null arrives as [] (numeric): the DAC closed the link.
                if isnumeric(line)
                    error('baselDAC:linkError', ...
                        'The connection to %s was closed by the DAC.', obj.comPort);
                end
                resp = string(char(line));
            else
                resp = readline(obj.client);
            end
        end

        function n = ioBytesAvailable(obj)
            % Bytes waiting to be read. Java socket: 1 if any (reader.ready,
            % which includes the reader's own buffer), else 0.
            if obj.ioJava
                try
                    n = double(obj.jReader.ready());
                catch ME
                    obj.ioJavaError(ME, 'read');
                end
            else
                n = obj.client.NumBytesAvailable;
            end
        end

        function chunk = ioReadChars(obj, n)
            % Read n waiting chars (tcpclient / serialport) or, on the Java
            % socket, every char that can be read without blocking.
            if obj.ioJava
                chunk = blanks(0);
                try
                    while obj.jReader.ready()
                        c = obj.jReader.read();
                        if c < 0, break; end
                        chunk(end+1) = char(c); %#ok<AGROW>
                    end
                catch ME
                    obj.ioJavaError(ME, 'read');
                end
            else
                chunk = read(obj.client, n, "char");
            end
        end

        function ioFlushInput(obj)
            % Discard unread input (tcpclient / serialport: flush both buffers,
            % as before; Java writes are sent immediately).
            if obj.ioJava
                try
                    k = 0;
                    while obj.jReader.ready() && k < 1e6
                        obj.jReader.read();
                        k = k + 1;
                    end
                catch ME
                    obj.ioJavaError(ME, 'flush');
                end
            else
                flush(obj.client);
            end
        end

        function t = ioGetTimeout(obj)
            % Read timeout [s].
            if obj.ioJava
                t = double(obj.client.getSoTimeout()) / 1000;
            else
                t = obj.client.Timeout;
            end
        end

        function ioJavaError(obj, ME, what)
            % Re-throw a Java I/O exception as baselDAC:linkError.
            error('baselDAC:linkError', 'Socket %s to %s failed: %s', ...
                what, obj.comPort, javaErrorText(ME));
        end

        function idn = identify(obj)
            idn = '';
            try
                idn = obj.rawQueryMultiline('IDN?');
            catch
            end
            if isempty(strtrim(idn))
                hint = '';
                if strcmp(obj.connectionType, 'tcpip')
                    hint = [' The socket opened but the DAC does not answer: its single Telnet' newline ...
                            'session is probably still held by another program (or a crashed one).' newline ...
                            'Close it, or select "Restart the device" -> "Restart Telnet now!" on the' newline ...
                            'front panel (outputs are not affected), then construct again.'];
                end
                error('baselDAC:noResponse', 'No answer to IDN? from %s.%s', obj.comPort, hint);
            end
        end

        function detectChannelCount(obj)
            modes = baselDAC.splitList(obj.rawQuery('ALL M?'));
            n = numel(modes);
            if ismember(n, [12 24]) && n ~= obj.numChannels
                warning('baselDAC:channelCount', ...
                    'The DAC reports %d channels (ALL M?); numChannels = %d was given. Using %d.', ...
                    n, obj.numChannels, n);
                obj.numChannels = n;
            end
        end

        % ---------------------------- state cache ---------------------------
        function ensureCaches(obj)
            N = obj.numChannels;
            if numel(obj.channelVoltages) ~= N, obj.channelVoltages = zeros(1, N); end
            if numel(obj.channelStatus)   ~= N, obj.channelStatus   = repmat({'OFF'}, 1, N); end
            if numel(obj.channelBW)       ~= N, obj.channelBW       = repmat({'LBW'}, 1, N); end
            if numel(obj.channelMode)     ~= N, obj.channelMode     = repmat({'DAC'}, 1, N); end
        end

        function modes = queryModes(obj)
            % ALL M? -> cache; returns 1 x N cellstr ('' where not reported).
            obj.ensureCaches();
            vals = upper(baselDAC.splitList(obj.rawQuery('ALL M?')));
            n = min(numel(vals), obj.numChannels);
            obj.channelMode(1:n) = vals(1:n);
            modes = repmat({''}, 1, obj.numChannels);
            modes(1:n) = vals(1:n);
        end

        function v = queryVoltages(obj)
            % ALL V? -> cache; returns 1 x N [V], NaN where no DAC value.
            obj.ensureCaches();
            vals = baselDAC.splitList(obj.rawQuery('ALL V?'));
            n = min(numel(vals), obj.numChannels);
            v = nan(1, obj.numChannels);
            for i = 1:n
                v(i) = baselDAC.hex2volt(vals{i});
            end
            obj.channelVoltages(1:n) = v(1:n);
        end

        function queryStatuses(obj)
            obj.ensureCaches();
            vals = upper(baselDAC.splitList(obj.rawQuery('ALL S?')));
            n = min(numel(vals), obj.numChannels);
            obj.channelStatus(1:n) = vals(1:n);
        end

        function queryBandwidths(obj)
            obj.ensureCaches();
            vals = upper(baselDAC.splitList(obj.rawQuery('ALL BW?')));
            n = min(numel(vals), obj.numChannels);
            obj.channelBW(1:n) = vals(1:n);
        end

        function assertWritable(obj, channels)
            % Refuse channels driven by a RAMP/STEP generator or an AWG, or
            % blocked by AWG-only mode. Uses the cache; re-reads it once if
            % it reports a conflict (the cache may be stale).
            obj.ensureCaches();
            if all(ismember(obj.channelMode(channels), {'DAC','SYN'}))
                return
            end
            m = obj.queryModes();
            m = m(channels);
            bad = ~ismember(m, {'DAC','SYN'});
            if any(bad)
                desc = strjoin(arrayfun(@(k) sprintf('CH%d=%s', channels(k), m{k}), ...
                    find(bad), 'UniformOutput', false), ', ');
                error('baselDAC:channelBusy', ...
                    ['Cannot write to %s. RMP: stop the ramp/step generator; AWG: stop the AWG; ' ...
                     '---: the board is in AWG-only mode.'], desc);
            end
        end

        function v = readStartVoltages(obj, channels)
            % Present output of 'channels' read from the DAC (two queries).
            % Errors unless every channel is in DAC mode with a valid value.
            m = obj.queryModes();
            m = m(channels);
            bad = ~strcmp(m, 'DAC');
            if any(bad)
                desc = strjoin(arrayfun(@(k) sprintf('CH%d=%s', channels(k), m{k}), ...
                    find(bad), 'UniformOutput', false), ', ');
                error('baselDAC:channelMode', ...
                    ['Cannot ramp %s (need mode DAC). RMP/AWG: stop the generator; ' ...
                     'SYN: baselDACSetUpdateMode(dac, board, 0); ---: AWG-only board.'], desc);
            end
            vAll = obj.queryVoltages();
            v = vAll(channels);
            if any(~isfinite(v))
                error('baselDAC:noStartVoltage', 'Could not read the present voltage of channel(s) %s.', ...
                    mat2str(channels(~isfinite(v))));
            end
        end

        function waitForIdleModes(obj, channels, timeout)
            % Wait until none of 'channels' is driven by a RAMP or an AWG.
            t0 = tic;
            while true
                m = obj.queryModes();
                busy = ismember(m(channels), {'RMP','AWG'});
                if ~any(busy), break; end
                if toc(t0) > timeout
                    error('baselDAC:stillBusy', 'Channel(s) %s still driven by a generator after %.0f s.', ...
                        mat2str(channels(busy)), timeout);
                end
                pause(0.05);
            end
            obj.queryVoltages();
        end

        function printStateSummary(obj)
            shown = false;
            for i = 1:obj.numChannels
                v = obj.channelVoltages(i);
                if ~strcmp(obj.channelMode{i}, 'DAC') || strcmp(obj.channelStatus{i}, 'ON') || ~(abs(v) <= 1e-5)
                    if isfinite(v), vs = sprintf('%+.6f V', v); else, vs = '   (no DAC value)'; end
                    fprintf('  CH%-2d  %s  %-3s  %-3s  %s\n', i, vs, obj.channelStatus{i}, ...
                        obj.channelBW{i}, obj.channelMode{i});
                    shown = true;
                end
            end
            if ~shown
                fprintf('  all channels OFF at 0 V, DAC mode\n');
            end
        end

        % ----------------------------- ramps ---------------------------------
        function rampAtRate(obj, channels, targets, rate)
            % Software ramp at no more than 'rate' [V/s]: steps of rate*SOFTRAMPPERIOD,
            % each followed by a SOFTRAMPPERIOD dwell (plus the handshake time, so
            % the real rate is somewhat lower). Inf: one step.
            [channels, targets] = obj.checkChannelsVoltages(channels, targets);
            v0 = obj.readStartVoltages(channels);
            dV = max(abs(targets - v0));
            if dV <= 1e-6
                baselDACSetVoltage(obj, channels, targets);
                return
            end
            if isinf(rate)
                baselDACSetVoltage(obj, channels, targets);
                return
            end
            stepV  = rate * obj.SOFTRAMPPERIOD;
            nSteps = max(1, ceil(dV / stepV));
            dwell  = max(dV / nSteps / rate, 2e-3);
            baselDACRampVoltage(obj, channels, targets, nSteps, dwell, ...
                'StartFrom', 'cache');
        end

        % ------------------------------ AWG ----------------------------------
        function g = checkAWG(obj, awg)
            g = regexprep(upper(strtrim(char(awg))), '^AWG-?', '');
            valid = {'A','B','E','C','D','F'};
            if obj.numChannels == 12
                valid = {'A','B','E'};
            end
            if ~any(strcmp(g, valid))
                error('baselDAC:badAWG', 'AWG must be one of %s on this %d-channel DAC (got "%s").', ...
                    strjoin(valid, '/'), obj.numChannels, char(awg));
            end
        end

        function a = availableAWGs(obj)
            if obj.numChannels == 12
                a = {'A','B','E'};
            else
                a = {'A','B','E','C','D','F'};
            end
        end

        function stepConv = stepIncrementConvention(obj, g, x0)
            % How many increments the STEP generator makes per cycle relative
            % to its "Steps per Cycle" (ST?): measured once per session with a
            % probe on the idle generator (parameters only), so the scan does
            % not depend on how the firmware counts the end points. The probe
            % starts at x0, the voltage the x channel already holds, so even a
            % firmware that preset the output on STAV would not move it.
            if ~isempty(obj.stepConvention)
                stepConv = obj.stepConvention;
                return
            end
            if x0 + 1 <= obj.VLIM, x1 = x0 + 1; else, x1 = x0 - 1; end
            obj.sendControl(sprintf('RMP-%s STAV %.6f', g, x0));
            obj.sendControl(sprintf('RMP-%s STOV %.6f', g, x1));
            obj.sendControl(sprintf('RMP-%s RT 0.050', g));
            st  = obj.controlQueryNum(sprintf('RMP-%s ST?', g));
            ssv = obj.controlQueryNum(sprintf('RMP-%s SSV?', g));
            stepConv = round(1 / abs(ssv)) - st;
            if ~ismember(stepConv, [0 -1])
                error('baselDAC:stepProbe', ...
                    'Unexpected STEP generator readback (ST = %d, SSV = %g for a 1 V span in 0.05 s).', st, ssv);
            end
            obj.stepConvention = stepConv;
        end

        function s = requireScan(obj)
            if isempty(obj.scan)
                error('baselDAC:noScan', 'No fast 2D scan configured. Call baselDACFast2DSetup first.');
            end
            s = obj.scan;
        end

        function finishScan(obj)
            s = obj.scan;
            if any(strcmp(s.trigger, {'start','line'}))
                obj.sendControl(sprintf('AWG-%s TM 0', s.generator), 0);
            end
            obj.releaseScanGenerators(s.generator);
            obj.queryModes();
            obj.queryVoltages();
            obj.syncBaseWorkspace('channelVoltages');
            obj.scan.finished = true;
        end

        function releaseScanGenerators(obj, g)
            % Put RMP-g back into RAMP mode and clear AS/RLD/AP of AWG-g. An
            % idle STEP generator restarts the 2D scan on the next AWG-g start
            % (Commander description 5.6.1) - including a start by other code,
            % e.g. a ccdShuttle move on the same board. The STEP generator
            % makes its last x step 5-10 ms after the AWG stops; wait for idle.
            try
                obj.pollControl(sprintf('RMP-%s S?', g), @(v) v == 0, 0.2, ...
                    sprintf('RMP-%s not idle', g), 0.01);
            catch
                obj.sendControl(sprintf('RMP-%s STOP', g));
            end
            obj.sendControl(sprintf('RMP-%s STEP 0', g));
            obj.sendControl(sprintf('AWG-%s AS 0', g));
            obj.sendControl(sprintf('AWG-%s RLD 0', g));
            obj.sendControl(sprintf('AWG-%s AP 0', g));
        end

        function printScanSummary(obj)
            s = obj.scan;
            fprintf('\nFast 2D scan on generator %s (RMP-%s = x, AWG-%s = y):\n', s.generator, s.generator, s.generator);
            fprintf('  x: CH %d, %+.6f -> %+.6f V, %d lines, step %.4g mV (lines at x0 + k*dx; the final\n', ...
                s.xChannel, s.xRange(1), s.xRange(2), s.nLines, 1e3 * (s.xAxis(2) - s.xAxis(1)));
            fprintf('     step to x1 carries no line)\n');
            fprintf('  y: CH %d, %+.6f -> %+.6f V, %d points, dwell %g us, line %.3f ms (%d AWG points)\n', ...
                s.yChannel, s.yRange(1), s.yRange(2), s.nY, s.dwell * 1e6, s.lineTime * 1e3, s.awgPoints);
            if s.adaptive
                fprintf('  adaptive shift: %+.6f V per line (reload adds ~%.1f ms per line)\n', ...
                    s.adaptiveShift, s.awgPoints * obj.RELOADPERPOINT * 1e3);
            end
            switch s.trigger
                case {'none','start'}
                    fprintf('  estimated duration: %.2f s\n', s.estDuration);
                otherwise
                    fprintf('  minimum line-to-line spacing: %.1f ms\n', s.minRetrigger * 1e3);
            end
            fprintf('  DAQ line trigger : %s\n', s.lineTriggerOut);
            fprintf('  DAQ point trigger: %s\n', s.pointTriggerOut);
            if s.awgPoints > s.nY
                fprintf('                     %d pulses per line: the last one is the return-to-y0 point - discard it\n', ...
                    s.awgPoints);
            end
            if any(strcmp(s.trigger, {'start','line'}))
                fprintf('  trigger input    : %s\n', s.triggerIn);
            end
            if strcmp(s.trigger, 'software')
                fprintf('  run: baselDACFast2DNextLine(dac) once per line\n\n');
            else
                fprintf('  run: baselDACFast2DStart(dac); baselDACFast2DWait(dac)\n\n');
            end
        end

        % ------------------------- low-level helpers -------------------------
        function controlGap(obj)
            % CONTROL commands at most ~100 Hz (manual ch. 4 / ch. 8).
            if ~isempty(obj.tLastCtrl)
                dt = toc(obj.tLastCtrl);
                if dt < obj.CTRLMINGAP
                    pause(obj.CTRLMINGAP - dt);
                end
            end
            obj.tLastCtrl = tic;
        end

        function v = pollControl(obj, q, isDone, timeout, what, interval)
            % Poll a numeric CONTROL query until isDone(value) or timeout.
            if nargin < 6, interval = 0.05; end
            t0 = tic;
            while true
                v = obj.controlQueryNum(q);
                if isDone(v), return; end
                if toc(t0) > timeout
                    error('baselDAC:pollTimeout', '%s (C %s -> %g after %.1f s).', what, q, v, timeout);
                end
                pause(interval);
            end
        end

        function collectStepReplies(obj, stepStr)
            % Read the replies to a ramp sent with 'Ack','end': one line per
            % level, in order. On a refused level or a missing reply, wait
            % for stragglers, discard them (so the next command's reply lines
            % up), re-read mode and voltage of every channel, then error.
            nSteps = numel(stepStr);
            bad = []; firstBad = '';
            for s = 1:nSteps
                resp = obj.ioReadLine();
                if isempty(resp) || any(ismissing(resp))
                    obj.discardRampReplies();
                    error('baselDAC:timeout', ...
                        ['Only %d of %d ramp levels were acknowledged. The outputs may not be ' ...
                         'at the target; the cache was re-read from the DAC.'], s - 1, nSteps);
                end
                r = strtrim(char(resp));
                if isempty(r) || any(r ~= '0' & r ~= ';')
                    bad(end+1) = s; %#ok<AGROW>
                    if isempty(firstBad), firstBad = r; end
                end
            end
            if ~isempty(bad)
                obj.discardRampReplies();
                codes = baselDAC.splitList(firstBad);
                code  = codes(~strcmp(codes, '0'));
                if isempty(code), code = {firstBad}; end
                error('baselDAC:rampStep', ...
                    ['%d of %d ramp levels were refused (first: level %d, "%s" -> %s: %s).\n' ...
                     'The other levels were applied. Present voltages re-read from the DAC.'], ...
                    numel(bad), nSteps, bad(1), stepStr(bad(1)), code{1}, baselDAC.errorText(code{1}));
            end
        end

        function discardRampReplies(obj)
            % After a failed deferred-ack ramp: let queued levels finish
            % (<= ~1 ms each), drop their replies, refresh mode and voltage.
            pause(0.1);
            obj.ioFlushInput();
            obj.queryModes();
            obj.queryVoltages();
            obj.syncBaseWorkspace('channelVoltages');
        end

        function logCommand(obj, cmd)
            obj.cmdLog{end+1} = cmd;
            if numel(obj.cmdLog) > obj.LOGLENGTH
                obj.cmdLog = obj.cmdLog(end-obj.LOGLENGTH+1:end);
            end
        end

        function noteConfigWrite(obj, cmd)
            % Bump awgEpoch(board) for every write that changes what an AWG
            % plays or how it is started: AWG-x settings and memory, WAV-x
            % and POLY-x (reach the AWG memory via WRITE/reload), and
            % RMP-x STEP 1 (couples RMP-x to AWG-x). Queries, START/STOP/HOLD
            % and RMP ramp settings are not counted. A = 1, B, E: lower
            % board (1); C, D, F: upper board (2); ALL: both. Counted before
            % sending: a write that fails still counts (errs on the safe side).
            if ~contains(cmd, '-') || endsWith(cmd, '?'), return; end
            tok = regexp(upper(cmd), '(AWG|WAV|POLY|RMP)-([A-F]+|ALL)\s+([^;]*)', 'tokens');
            if isempty(tok), return; end
            tok  = vertcat(tok{:});                                     % n x 3 cellstr
            arg  = strtrim(tok(:, 3));
            keep = ~endsWith(arg, '?') & ~ismember(arg, {'START', 'STOP', 'HOLD'});
            isRmp = strcmp(tok(:, 1), 'RMP');
            if any(isRmp)
                keep(isRmp) = keep(isRmp) & ~cellfun(@isempty, regexp(arg(isRmp), '^STEP\s+1$', 'once'));
            end
            grp = tok(keep, 2);
            if isempty(grp), return; end
            isAll = strcmp(grp, 'ALL');
            letters = [grp{~isAll}];
            hit = [any(isAll) || any(ismember('ABE', letters)), ...
                   any(isAll) || any(ismember('CDF', letters))];
            obj.awgEpoch(hit) = obj.awgEpoch(hit) + 1;
        end

        function pass = reportResults(~, results)
            fprintf('\n--- summary ---------------------------------------\n');
            for i = 1:numel(results)
                if results(i).pass, tag = 'PASS'; else, tag = 'FAIL'; end
                fprintf(' [%s] %-34s %s\n', tag, results(i).name, results(i).detail);
            end
            pass = all([results.pass]);
            if pass
                fprintf('--- all checks passed -----------------------------\n\n');
            else
                fprintf('--- %d check(s) FAILED ----------------------------\n\n', ...
                    sum(~[results.pass]));
            end
        end

        function flushChunk(obj, chunk)
            if isempty(chunk), return; end
            cmd  = strjoin(chunk, ';');
            resp = obj.rawQuery(cmd);
            obj.checkErrorCodes(resp, cmd);
        end

        function checkErrorCodes(obj, resp, cmd) %#ok<INUSL>
            codes = baselDAC.splitList(resp);
            bad = find(~strcmp(codes, '0'));
            if ~isempty(bad)
                if numel(cmd) > 200
                    cmdShown = [cmd(1:200) ' ...'];
                else
                    cmdShown = cmd;
                end
                msg = sprintf('Command "%s" returned error code(s):', cmdShown);
                for k = bad(1:min(end, 10))
                    msg = sprintf('%s\n  [%d] %s -> %s', msg, k, codes{k}, ...
                        baselDAC.errorText(codes{k}));
                end
                error('baselDAC:deviceError', '%s', msg);
            end
        end

        function checkChannel(obj, channels)
            if ~isnumeric(channels) || isempty(channels) || any(channels < 1) || ...
                    any(channels > obj.numChannels) || any(mod(channels,1) ~= 0)
                error('baselDAC:badChannel', ...
                    'DAC channel must be an integer between 1 and %d.', obj.numChannels);
            end
        end

        function [channels, voltages] = checkChannelsVoltages(obj, channels, voltages)
            obj.checkChannel(channels);
            channels = double(channels(:).');
            if numel(unique(channels)) ~= numel(channels)
                error('baselDAC:duplicateChannel', 'Channel list contains duplicates: %s.', mat2str(channels));
            end
            if ~isnumeric(voltages) || isempty(voltages)
                error('baselDAC:badVoltage', 'Voltages must be numeric.');
            end
            if isscalar(voltages)
                voltages = repmat(voltages, 1, numel(channels));
            end
            voltages = double(voltages(:).');
            if numel(channels) ~= numel(voltages)
                error('baselDAC:sizeMismatch', ...
                    'Number of channels (%d) and voltages (%d) must match.', ...
                    numel(channels), numel(voltages));
            end
            if any(~isfinite(voltages))
                error('baselDAC:nonFinite', 'Voltages must be finite (got %s).', mat2str(voltages));
            end
            if any(abs(voltages) > obj.VLIM)
                error('baselDAC:vRange', 'Voltages must be within +/-10 V.');
            end
        end

        function syncBaseWorkspace(obj, prop)
            % Keeps a copy of the object handle's property visible in the
            % base workspace, the way sigDAC does with evalin. Harmless if
            % the variable does not exist (handle objects update anyway).
            if isempty(obj.name), return; end
            try
                if evalin('base', sprintf('exist(''%s'',''var'')', obj.name)) == 0
                    return
                end
                assignin('base', 'baselDAC_tmp_', obj.(prop));
                evalin('base', sprintf('%s.%s = baselDAC_tmp_; clear baselDAC_tmp_;', ...
                    obj.name, prop));
            catch
            end
        end

        function fastSet(obj, cmd)
            % FASTSET  Hot-path write/read: no flush, no verbose echo. Safe
            %   without flush() because each write is paired with one read.
            obj.ioWriteLine(cmd);
            resp = obj.ioReadLine();
            if isempty(resp) || ismissing(resp)
                error('baselDAC:timeout', 'No response to "%s".', cmd);
            end
            r = strtrim(char(resp));
            if isempty(r) || any(r ~= '0' & r ~= ';')
                obj.checkErrorCodes(r, char(cmd));
            end
        end
    end

    % ====================================================================
    %  STATIC HELPERS
    % ====================================================================
    methods (Static)
        function d = volt2code(v)
            % VOLT2CODE  Voltage(s) [-10,+10] V -> 24-bit DAC code(s).
            %   Non-finite input is an error (min/max would silently turn NaN
            %   into +/-10 V).
            if any(~isfinite(v(:)))
                error('baselDAC:nonFinite', 'Voltage must be finite.');
            end
            v = min(max(v, -baselDAC.VLIM), baselDAC.VLIM);
            d = round((v + baselDAC.VLIM) * baselDAC.LSBperVolt);
            d = min(max(d, 0), 16777215);
        end

        function h = volt2hex(v)
            % VOLT2HEX  Voltage [-10,+10] V -> 6-character 24-bit HEX string.
            %   DACval = round((V + 10) * 838860.74),   0x7FFFFF = 0 V
            h = upper(dec2hex(baselDAC.volt2code(v), 6));
        end

        function v = hex2volt(h)
            % HEX2VOLT  6-character 24-bit HEX string -> voltage [V].
            h = strtrim(char(h));
            if isempty(h) || any(~isstrprop(h, 'xdigit'))
                v = NaN;
                return
            end
            v = hex2dec(h) / baselDAC.LSBperVolt - baselDAC.VLIM;
        end

        function parts = splitList(resp)
            % SPLITLIST  Split a semicolon-separated device response.
            parts = strtrim(strsplit(strtrim(char(resp)), ';'));
            parts = parts(~cellfun(@isempty, parts));
        end

        function s = firstLine(txt)
            parts = strtrim(regexp(char(txt), '\r\n|\r|\n', 'split'));
            parts = parts(~cellfun(@isempty, parts));
            if isempty(parts), s = ''; else, s = parts{1}; end
        end

        function [type, addr] = resolveAddress(port, connection)
            addr = strtrim(port);
            isDottedQuad = ~isempty(regexp(addr, '^\d{1,3}(\.\d{1,3}){3}$', 'once'));
            if strcmp(connection, 'auto')
                if isDottedQuad, type = 'tcpip'; else, type = 'serial'; end
            else
                type = connection;
            end
            % The device LCD shows the address zero-padded (192.168.000.005).
            % MATLAB's resolver will not parse leading-zero octets as an IP
            % address and falls through to a DNS lookup, so strip them.
            if strcmp(type, 'tcpip') && isDottedQuad
                octets = strsplit(addr, '.');
                addr = strjoin(cellfun(@(o) sprintf('%d', str2double(o)), octets, ...
                    'UniformOutput', false), '.');
            end
        end

        function ch = awgBoardChannels(g)
            if any(strcmp(g, {'A','B','E'}))
                ch = 1:12;
            else
                ch = 13:24;
            end
        end

        function p = awgPins(g)
            % Rear-panel D-SUB 25 pins (User's Manual 1.3a, ch. 10).
            lowB = {'A','B','E'};
            highB = {'C','D','F'};
            k = find(strcmp(lowB, g), 1);
            if ~isempty(k)
                p.connector = 'L-DAC Digital I/O';
            else
                k = find(strcmp(highB, g), 1);
                p.connector = 'H-DAC Digital I/O';
            end
            p.syncOut = 1 + k;      % Sync Out AWG-x: high for the first 50 % of the points
            p.clkOut  = 4 + k;      % CLK Out AWG-x : 5 us pulse per point (IIa)
            p.trigIn  = 8 + k;      % Trig In AWG-x : also on the BNC below the D-SUB
        end

        function c = triggerModeCode(mode)
            c = find(strcmp(mode, {'disable','start','startstop','step'}), 1) - 1;
        end

        function [ok, detail] = conversionTest()
            % CONVERSIONTEST  Check volt2hex/hex2volt against the table in
            %   section 9 of the manual. Needs no hardware.
            table = { '+10', 10, 'FFFFFF'; '+5', 5, 'BFFFFF'; '+1', 1, '8CCCCC'; ...
                       '0',  0, '7FFFFF'; '-1', -1, '733333'; '-5', -5, '400000'; ...
                      '-10', -10, '000000' };
            bad = {};
            for i = 1:size(table, 1)
                h = baselDAC.volt2hex(table{i,2});
                if ~strcmpi(h, table{i,3})
                    bad{end+1} = sprintf('%s V -> %s (expected %s)', ...
                        table{i,1}, h, table{i,3}); %#ok<AGROW>
                end
            end
            % round-trip a sweep through the full range
            vTest = linspace(-10, 10, 501);
            vBack = arrayfun(@(v) baselDAC.hex2volt(baselDAC.volt2hex(v)), vTest);
            maxErr = max(abs(vBack - vTest));
            if maxErr > 1.2e-6      % must be within 1 LSB (1.192093 uV)
                bad{end+1} = sprintf('round-trip error %.2e V exceeds 1 LSB', maxErr);
            end
            % non-finite input must be rejected, not clamped to +/-10 V
            try
                baselDAC.volt2hex(NaN);
                bad{end+1} = 'volt2hex(NaN) did not raise an error';
            catch
            end

            ok = isempty(bad);
            if ok
                detail = sprintf('manual table matches, round-trip max err %.2e V, NaN rejected', maxErr);
            else
                detail = strjoin(bad, '; ');
            end
        end

        function txt = errorText(code)
            % ERRORTEXT  Human-readable meaning of a device error code.
            switch char(code)
                case '0', txt = 'no error';
                case '1', txt = 'invalid DAC channel / memory / polynomial';
                case '2', txt = 'missing or invalid parameter';
                case '3', txt = 'value out of range';
                case '4', txt = 'mistyped command';
                case '5', txt = 'writing not allowed (RAMP/STEP or AWG running on this channel, or AWG-only board)';
                otherwise, txt = 'unrecognised response';
            end
        end
    end
end

% ========================================================================
%  LOCAL FUNCTION: connections opened by baselDAC objects in this session
% ========================================================================
function out = connectionRegistry(action, key, entry)
%CONNECTIONREGISTRY  Remembers which client object holds which address, so a
%   new baselDAC on the same address can close a connection left open by an
%   older object (the DAC accepts one Telnet client; a COM port can be opened
%   once). Entries are struct('client', c, 'owner', id); 'remove' with an id
%   only removes the entry owned by that id.
    persistent reg
    if isempty(reg)
        reg = containers.Map('KeyType', 'char', 'ValueType', 'any');
    end
    out = [];
    switch action
        case 'get'
            if isKey(reg, key), out = reg(key); end
        case 'set'
            reg(key) = entry;
        case 'remove'
            if isKey(reg, key)
                cur = reg(key);
                if nargin < 3 || strcmp(cur.owner, entry)
                    remove(reg, key);
                end
            end
    end
end

% ========================================================================
%  LOCAL FUNCTIONS: transport-independent open / close of a client object
% ========================================================================
function tf = clientIsOpen(c)
%CLIENTISOPEN  True if c (java.net.Socket, tcpclient or serialport) is open.
    if isjava(c)
        tf = c.isConnected() && ~c.isClosed();
    else
        tf = isvalid(c);
    end
end

function clientClose(c)
%CLIENTCLOSE  Close a java.net.Socket, or delete a tcpclient / serialport.
    if isjava(c)
        c.close();
    else
        delete(c);
    end
end

function txt = javaErrorText(ME)
%JAVAERRORTEXT  The "java....Exception: ..." line of a Java error, else the message.
    txt = ME.message;
    tok = regexp(txt, '(java\.[\w\.$]*(Exception|Error)[^\r\n]*)', 'tokens', 'once');
    if ~isempty(tok), txt = tok{1}; end
end