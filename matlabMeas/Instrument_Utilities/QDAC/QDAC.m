classdef QDAC < handle
    %QDAC  Interface class for the Quantum Machines (QDevil) QDAC-II Compact.
    %
    %   Refactor of the lab's original QDAC class. All public method names of
    %   the original class are kept, so setDACVolts, rampDACVolts and the DAC
    %   GUI continue to work. New functionality follows the same naming style.
    %
    %   CONNECTING
    %       qdac = QDAC('192.168.8.197', 24, 'qdac');               % Ethernet, port 5025
    %       qdac = QDAC('192.168.8.197', 24, 'qdac', 'SlewRate', 1); % + 1 V/s DC slew limit
    %       qdac = QDAC('COM5', 24, 'qdac');                        % USB-serial, 921600 Bd
    %       qdac = QDAC('192.168.8.197', 24, 'qdac', 'Transport', 'tcpclient'); % old transport
    %
    %   TRANSPORT (Ethernet): a java.net.Socket by default (Nagle off). Change
    %   note, Dec 2026: tcpclient took ~15 ms per query round trip on Windows,
    %   java.net.Socket ~0.5 ms (measured). 'Transport','tcpclient' restores
    %   the previous behaviour. USB-serial always uses serialport.
    %
    %   DC OUTPUTS
    %       QDACSetVoltage(qdac, [1 2 3], [0.1 -0.2 0.5]);  % FIXed mode, immediate
    %       QDACSetVoltage(qdac, [1 2], [0.3 -0.3], 'Sync', true);  % same 1 us sample
    %       v = QDACGetVoltage(qdac, 1:24);                  % numeric, caller order
    %       QDACRampVoltage(qdac, [1 2], [1 -1], 200, 1e-3, 'Wait', true);
    %       QDACSmoothRampVoltage(qdac, 3, 0.5, 2.0);        % analog ramp, 2 s
    %       QDACSetSlewRate(qdac, 1:24, 1);                  % 1 V/s hardware limit
    %
    %   DC LIST (one voltage sequence per channel, >= 2 us per point)
    %       QDACListSetup(qdac, [3 4], V, 'Dwell', 10e-6, 'Count', 5);  % V: 2 x N [V]
    %       QDACListStart(qdac, [3 4]);                      % synchronised start
    %       QDACListWait(qdac, [3 4]);
    %
    %   FUNCTION GENERATORS (sine / square / triangle; summed with DC and AWG)
    %       QDACFunctionSetup(qdac, 7, 'SINE', 'Frequency', 1e3, 'Span', 0.1, 'Count', 50);
    %       QDACGenStart(qdac, 7, 'SINE');   QDACGenWait(qdac, 7, 'SINE');
    %
    %   CURRENT SENSING
    %       I = QDACReadCurrent(qdac, 1:8);                  % [A], immediate
    %       QDACCurrentArm(qdac, 1:8, 3, 'Count', 2);        % sample on internal trigger 3
    %       I = QDACCurrentFetch(qdac, 1:8);                 % cell, one vector per channel
    %       R = QDACLeakageMatrix(qdac, 1:8, 0.01, 'NPLC', 2);  % gate-to-gate leakage [Ohm]
    %
    %   ARBITRARY WAVEFORM GENERATOR (one per channel, 1 MS/s, traces in [-1,1])
    %       QDACUploadTrace(qdac, 'pulse', y);               % defines + uploads
    %       QDACAWGSetup(qdac, [5 6], 'pulse', 'Scale', 0.2, 'Count', 10);
    %       QDACAWGStart(qdac, [5 6]);                       % synchronised start
    %       QDACAWGWait(qdac, [5 6]);
    %
    %   TRIGGERS
    %       n = QDACAllocateTrigger(qdac, 'my scan');        % reserve a free internal trigger
    %       QDACSetMarker(qdac, 3, 'DC', 'SSTART', n);       % fire n at every LIST step
    %       QDACRouteTriggerOut(qdac, 1, n, 'Delay', 2e-6);  % ... and on rear Trigger Out 1
    %
    %   DIAGNOSTICS
    %       QDACSetMonitor(qdac, 7);                         % front-panel monitor SMA -> ch 7
    %       T = QDACMonitorScan(qdac, 1:24, 'Dwell', 0.5);   % step monitor through channels
    %       D = QDACDiagnostics(qdac);                       % state snapshot + error queue
    %
    %   SAFETY NOTES (QDAC-II Compact operation manual / command reference)
    %   ----------------------------------------------------------------
    %   1. With FILTer = DC (25-bit resolution enhancement) only the DC
    %      generator in FIXed mode works: no SWEep, no LIST, no waveform
    %      generators, and the slew rate is clamped to >= 40 V/s. Ramps on
    %      such channels are therefore stepped from MATLAB (software ramp).
    %   2. Do not change the voltage RANGe at non-zero output. This class
    %      refuses to, and re-writes 0 V after a range change (manual 2024-10).
    %   3. A finite DC slew rate is a safety net, not a replacement for
    %      SWEep: an ABORt stops a sweep but NOT a slew-limited transition.
    %   4. All five generators of a channel (DC, sine, square, triangle, AWG)
    %      are summed. Exceeding the range clips silently; QDACAWGSetup and
    %      QDACFunctionSetup warn when the expected peak exceeds the range.
    %   5. *RST returns all outputs to 0 V in one step. qDACReset ramps to
    %      0 V first unless 'Force' is given.
    %   6. Firmware 13-1.57 (manual App. A): a value written with
    %      SOUR:VOLT:TRIG but not yet triggered is APPLIED when the filter is
    %      switched to or from DC. setQDACLowPass refuses while SOUR:VOLT:TRIG?
    %      differs from SOUR:VOLT? (also the case mid-slew); 'Sync' updates
    %      never leave an untriggered value behind. Triggered DC updates do
    %      not work in FILTer = DC, so 'Sync' refuses such channels.
    %   7. A LIST jumps to its first value when triggered. QDACListSetup
    %      warns when that jump exceeds listJumpWarn on a channel without a
    %      finite DC slew rate.
    %   8. At most 8 TCP connections per instrument (manual 4.3.1). Clear
    %      stale QDAC objects - including those still held by ccdShuttle
    %      objects - or the instrument stops accepting new ones.
    %
    %   References: QDAC-II Compact Command Reference v1.2 (2025),
    %               QDAC-II Compact Operation Manual (2024-10-28).

    % =====================================================================
    %  PROPERTIES
    % =====================================================================
    properties
        IPAddress                       % IP address (Ethernet) or '' for serial
        comPort                         % COM port (serial) or '' for Ethernet
        connectionType                  % 'tcpip' | 'serial'
        client                          % java.net.Socket, tcpclient or serialport object
        name                            % variable name in the base workspace (GUI)
        identifier                      % *IDN? response
        numChannels {mustBeNumeric}     % 24 on the QDAC-II Compact
        channelVoltages                 % 1 x N cached DC targets [V] (read by the GUI)
        channelRange                    % 1 x N cellstr 'LOW' (+/-2 V) | 'HIGH' (+/-10 V)
        channelFilter                   % 1 x N cellstr 'DC' | 'MED' | 'HIGH'
        channelCurrentRange             % 1 x N cellstr 'LOW' (200 nA) | 'HIGH' (10 mA)
        channelSlew                     % 1 x N cached DC slew rates [V/s] (Inf = none)
        rangeLimits                     % struct: .LOW, .HIGH = 2 x N [min; max] in V
        monitorChannel = 0              % channel routed to the monitor SMA (0 = none)
        syncTrigger    = 14             % internal trigger reserved for synchronised starts
        autoCheckErrors = true          % query SYST:ERR:ALL? after each high-level call
        verbose        = false          % echo every SCPI line to the console
        settleTolerance = 1e-4          % [V] |readback - target| accepted as settled
        batchWrites    = true           % coalesce consecutive writes into one TCP send
        listJumpWarn   = 1e-3           % [V] QDACListSetup warns above this start jump
        forceSweepUp   = false          % also send SOUR:SWE:DIR UP before ramps (the
                                        % Compact reference does not document SWE:DIR;
                                        % enable only if SOUR1:SWE:DIR? answers)
    end

    properties (SetAccess = private)
        scpiLog = {}                    % last SCPI_LOG_LENGTH commands (debugging)
        firmware = ''                   % firmware field of *IDN?
        transport = ''                  % 'java' | 'tcpclient' | 'serialport'
    end

    properties (Access = private)
        pendingWrites = {}              % writes queued while batching
        batchDepth    = 0               % > 0 while inside a batch scope
        traceSizes                      % containers.Map: trace name -> points
        traceMaxAbs                     % containers.Map: trace name -> max|y|
        triggerOwners                   % containers.Map: internal trigger -> owner label
        connKey       = ''              % key in the open-connection counter
        ioJava        = false           % true: client is a java.net.Socket
        jOut          = []              % java.io.OutputStream of the socket
        jReader       = []              % java.io.BufferedReader (ISO-8859-1) on its input
    end

    properties (Constant)
        SAMPLE_PERIOD       = 1e-6      % [s] generator sample interval (1 MS/s)
        MIN_DWELL           = 2e-6      % [s] minimum SWEep/LIST dwell
        MAX_DWELL           = 36000     % [s]
        MIN_SLEW            = 0.01      % [V/s]
        MAX_SLEW            = 2e7       % [V/s] (= INF)
        DC_FILTER_MIN_SLEW  = 40        % [V/s] clamp when FILTer = DC
        MAX_SWEEP_POINTS    = 2097152
        MAX_TRACE_POINTS    = 6291456
        MAX_TRACES          = 24
        MAX_TRACE_NAME      = 15        % characters
        N_INTERNAL_TRIGGERS = 14
        N_TRIGGER_OUTPUTS   = 5
        SENSE_SAMPLE        = 1/3000    % [s] current-sensor ADC sample interval
        SOFT_RAMP_DWELL     = 5e-3      % [s] step period of MATLAB-stepped ramps
        SCPI_LOG_LENGTH     = 50
        SERIAL_BAUD         = 921600
        MAX_LIST_POINTS     = 2097152
        MAX_SENSE_COUNT     = 65535     % SENS:COUN; buffer holds 65536 readings
        MAX_CONNECTIONS     = 8         % concurrent TCP connections (manual 4.3.1)
        SYNC_OWNER          = 'QDAC sync start'
    end

    % =====================================================================
    %  CONSTRUCTOR / DESTRUCTOR
    % =====================================================================
    methods
        function obj = QDAC(address, numChannels, name, opts)
            % QDAC  Open a connection to a QDAC-II Compact and read its state.
            %   address      dotted IPv4 address ('192.168.8.197') or COM port
            %   numChannels  number of channels (default 24)
            %   name         variable name in the base workspace (default 'qdac')
            %
            %   Name-value options
            %     'TcpPort'         5025 (SCPI socket)
            %     'Timeout'         10 s
            %     'Connection'      'auto' | 'tcpip' | 'serial'
            %     'Transport'       'auto' (default) | 'java' | 'tcpclient'.
            %                       Ethernet: 'auto' = 'java' (java.net.Socket,
            %                       Nagle off; Timeout also limits the connect),
            %                       or tcpclient with a warning if MATLAB has no
            %                       Java; 'tcpclient' = MATLAB tcpclient as before.
            %                       Serial: always serialport; 'java' is an error,
            %                       'tcpclient' is ignored.
            %     'SlewRate'        [] (leave as is) or V/s applied to all channels
            %     'AutoCheckErrors' true
            %     'Verbose'         false
            arguments
                address             (1,:) char
                numChannels         (1,1) double {mustBeInteger, mustBePositive, mustBeLessThanOrEqual(numChannels, 24)} = 24
                name                (1,:) char = 'qdac'
                opts.TcpPort        (1,1) double = 5025
                opts.Timeout        (1,1) double {mustBePositive} = 10
                opts.Connection     (1,:) char {mustBeMember(opts.Connection, {'auto','tcpip','serial'})} = 'auto'
                opts.Transport      (1,:) char {mustBeMember(opts.Transport, {'auto','java','tcpclient'})} = 'auto'
                opts.SlewRate       double = []
                opts.AutoCheckErrors (1,1) logical = true
                opts.Verbose        (1,1) logical = false
            end

            obj.name            = name;
            obj.numChannels     = numChannels;
            obj.verbose         = opts.Verbose;
            obj.autoCheckErrors = opts.AutoCheckErrors;
            obj.traceSizes      = containers.Map('KeyType', 'char', 'ValueType', 'double');
            obj.traceMaxAbs     = containers.Map('KeyType', 'char', 'ValueType', 'double');

            % --- serial vs. Ethernet -------------------------------------
            isDottedQuad = ~isempty(regexp(address, '^\s*\d{1,3}(\.\d{1,3}){3}\s*$', 'once'));
            if strcmp(opts.Connection, 'auto')
                if isDottedQuad, obj.connectionType = 'tcpip'; else, obj.connectionType = 'serial'; end
            else
                obj.connectionType = opts.Connection;
            end

            switch obj.connectionType
                case 'tcpip'
                    % Strip zero-padded octets (192.168.008.197 -> 192.168.8.197),
                    % otherwise MATLAB attempts a DNS lookup.
                    octets = strsplit(strtrim(address), '.');
                    address = strjoin(cellfun(@(o) sprintf('%d', str2double(o)), ...
                        octets, 'UniformOutput', false), '.');
                    obj.IPAddress = address;
                    obj.comPort   = '';
                    try
                        useJava = ~strcmp(opts.Transport, 'tcpclient');
                        if useJava
                            try
                                obj.ioOpenJava(address, opts.TcpPort, opts.Timeout, opts.Timeout);
                            catch MEj
                                % No JVM (e.g. R2026b+ without an OpenJDK): 'auto'
                                % falls back to tcpclient, an explicit 'java' fails.
                                if ~strcmp(MEj.identifier, 'QDAC:noJava') || strcmp(opts.Transport, 'java')
                                    rethrow(MEj);
                                end
                                warning('QDAC:noJava', '%s Using tcpclient (slower).', MEj.message);
                                useJava = false;
                            end
                        end
                        if ~useJava
                            obj.client = tcpclient(address, opts.TcpPort, 'Timeout', opts.Timeout);
                            obj.transport = 'tcpclient';
                        end
                    catch ME
                        error('QDAC:noConnection', ...
                            ['Could not open %s:%d.\n  - Check the address shown by ' ...
                             'SYST:COMM:LAN:IPAD? over USB.\n  - Port must be 5025.\n' ...
                             '  - Plug Ethernet in before power-up for DHCP.\n' ...
                             'Original error: %s'], address, opts.TcpPort, ME.message);
                    end
                case 'serial'
                    if strcmp(opts.Transport, 'java')
                        error('QDAC:badTransport', ...
                            ['''Transport'', ''java'' is for Ethernet only; %s is a serial ' ...
                             'connection (serialport). Omit ''Transport''.'], address);
                    end
                    obj.IPAddress = '';
                    obj.comPort   = address;
                    obj.client    = serialport(address, QDAC.SERIAL_BAUD, 'Timeout', opts.Timeout);
                    obj.transport = 'serialport';
            end
            % Count open connections per address: the instrument accepts at
            % most MAX_CONNECTIONS, and objects held elsewhere (ccdShuttle,
            % pinout structs) keep theirs open.
            obj.connKey = upper(address);
            nOpen = QDAC.connectionCount(obj.connKey, +1);
            if strcmp(obj.connectionType, 'tcpip') && nOpen > QDAC.MAX_CONNECTIONS / 2
                warning('QDAC:manyConnections', ...
                    ['%d QDAC objects in this MATLAB session are connected to %s (instrument ' ...
                     'limit %d). Old objects stay connected while something still holds them, ' ...
                     'e.g. ccdShuttle objects: clear those and the old QDAC variables.'], ...
                    nOpen, address, QDAC.MAX_CONNECTIONS);
            end
            % Commands end in LF; responses (except binary blocks) end in LF.
            if ~obj.ioJava, configureTerminator(obj.client, "LF"); end
            pause(0.2);
            obj.ioFlushInput();

            % --- identify ------------------------------------------------
            obj.identifier = obj.scpiQuery('*IDN?');
            idn = strtrim(strsplit(obj.identifier, ','));
            if numel(idn) >= 4, obj.firmware = idn{4}; end
            fprintf('Connected: %s\n', obj.identifier);
            if ~contains(upper(obj.identifier), 'QDAC-II')
                warning('QDAC:unexpectedModel', ...
                    'Unexpected *IDN? response "%s". Is this a QDAC-II?', obj.identifier);
            end

            % Stale errors from a previous session are reported, not thrown.
            stale = obj.scpiQuery('SYST:ERR:ALL?');
            if QDAC.errorCode(stale) ~= 0
                warning('QDAC:staleErrors', 'Error queue at connect (now cleared): %s', stale);
            end

            % --- read back state -----------------------------------------
            QDACRefresh(obj);
            if ~isempty(opts.SlewRate)
                QDACSetSlewRate(obj, 1:obj.numChannels, opts.SlewRate);
            end
            obj.finish('QDAC constructor');
        end

        function delete(obj)
            % DELETE  Release the socket / serial port (called by clear).
            try
                if ~isempty(obj.client), obj.ioFlushInput(); end
            catch
            end
            if ~isempty(obj.client) && ~isempty(obj.connKey)
                QDAC.connectionCount(obj.connKey, -1);
            end
            obj.ioClose();
        end

        function QDACClose(obj)
            % QDACCLOSE  Explicitly release the connection.
            delete(obj);
        end

        function QDACRefresh(obj)
            % QDACREFRESH  Re-read voltages, ranges, filters, limits and
            %   monitor routing from the instrument into the cached properties.
            ch = 1:obj.numChannels;
            obj.channelVoltages     = QDACGetVoltage(obj, ch);
            obj.channelRange        = cellfun(@QDAC.normalizeRange, ...
                obj.queryList('SOUR:RANG?', ch), 'UniformOutput', false);
            obj.channelFilter       = cellfun(@QDAC.normalizeFilter, ...
                obj.queryList('SOUR:FILT?', ch), 'UniformOutput', false);
            obj.channelCurrentRange = cellfun(@QDAC.normalizeRange, ...
                obj.queryList('SENS:RANG?', ch), 'UniformOutput', false);
            obj.channelSlew = QDACGetSlewRate(obj, ch);
            % Calibrated range limits (documented "primarily for drivers").
            lim.LOW  = [obj.queryNum('SOUR:RANG:LOW:MIN?',  ch); ...
                        obj.queryNum('SOUR:RANG:LOW:MAX?',  ch)];
            lim.HIGH = [obj.queryNum('SOUR:RANG:HIGH:MIN?', ch); ...
                        obj.queryNum('SOUR:RANG:HIGH:MAX?', ch)];
            % Fall back to nominal values for anything that did not parse.
            lim.LOW(1,  isnan(lim.LOW(1,:)))  = -2;  lim.LOW(2,  isnan(lim.LOW(2,:)))  = 2;
            lim.HIGH(1, isnan(lim.HIGH(1,:))) = -10; lim.HIGH(2, isnan(lim.HIGH(2,:))) = 10;
            obj.rangeLimits = lim;
            obj.monitorChannel = QDACQueryMonitor(obj);
        end
    end

    % =====================================================================
    %  DC VOLTAGE: SET / GET / RAMP
    % =====================================================================
    methods
        function QDACSetVoltage(obj, channels, voltages, opts)
            % QDACSETVOLTAGE  Set DC voltages in FIXed mode.
            %   Steps immediately unless a finite slew rate is set
            %   (QDACSetSlewRate), in which case the hardware ramps at that rate.
            %   voltages may be a scalar (applied to all channels).
            %
            %   'Sync', true  All channels change on the same 1 us sample.
            %       Without it the instrument executes one channel after the
            %       other (manual 6.2), and every distinct value is a separate
            %       command. Implemented with SOUR:VOLT:TRIG, armed on the
            %       internal trigger syncTrigger and fired with TINT. Stops a
            %       running SWEep/LIST on these channels first. Refused for
            %       FILTer = DC channels (triggered DC values do not work there,
            %       manual App. A).
            arguments
                obj
                channels
                voltages
                opts.Sync (1,1) logical = false
            end
            [ch, v] = obj.checkChannelsVoltages(channels, voltages);
            if opts.Sync && numel(ch) > 1
                obj.syncSetVoltage(ch, v);
            else
                b = obj.batch();    % mode + all values in one TCP send
                obj.scpiWrite(['SOUR:DC:MODE FIX,' QDAC.chanList(ch)]);
                obj.writeGrouped('SOUR:VOLT', ch, v);
                clear b
            end
            obj.channelVoltages(ch) = v;
            obj.finish('QDACSetVoltage');
        end

        function v = QDACGetVoltage(obj, channels)
            % QDACGETVOLTAGE  Present DC generator output [V], in the order of
            %   'channels'. Works in any DC mode; no side effects.
            ch = obj.checkChannels(channels);
            v  = obj.queryNum('SOUR:VOLT?', ch);
        end

        function QDACRampVoltage(obj, channels, voltages, numSteps, dwell, opts)
            % QDACRAMPVOLTAGE  Staircase ramp from the present voltage to target.
            %   QDACRampVoltage(qdac, ch, v)                 100 steps, 1 ms each
            %   QDACRampVoltage(qdac, ch, v, numSteps, dwell, 'Wait', true)
            %
            %   numSteps  number of INCREMENTS (>= 1). Step size
            %                 dV = (target - start) / numSteps
            %             Levels start + k*dV, k = 1 ... numSteps: the first
            %             increment is applied at once, the target is the last level.
            %                 0 -> 1 V, numSteps = 2:  0.5, 1.0 V
            %                 0 -> 1 V, numSteps = 5:  0.2, 0.4, 0.6, 0.8, 1.0 V
            %             Duration numSteps * dwell. Same convention as
            %             baselDACRampVoltage.
            %             Hardware mapping: SWE:STAR = start + dV, SWE:STOP = target,
            %             SWE:POIN = numSteps  ->  spacing (STOP-STAR)/(POIN-1) = dV.
            %   dwell     time per level [s], 2e-6 ... 36000, rounded to 1 us
            %   'Wait'    block until all channels have settled at the target
            %   'Timeout' [s] for 'Wait' (default: estimated from the ramp)
            %   Give numSteps and dwell explicitly when using 'Wait'/'Timeout'.
            %
            %   Channels in FILTer = DC cannot run SWEeps; they are stepped from
            %   MATLAB instead (blocking, step period >= SOFT_RAMP_DWELL).
            arguments
                obj
                channels
                voltages
                numSteps     (1,1) double {mustBeInteger, mustBePositive} = 100
                dwell        (1,1) double = 1e-3
                opts.Wait    (1,1) logical = true
                opts.Timeout (1,1) double = NaN
            end
            [ch, v] = obj.checkChannelsVoltages(channels, voltages);
            if numSteps > QDAC.MAX_SWEEP_POINTS
                error('QDAC:badNumSteps', 'numSteps must be 1 ... %d (got %d).', ...
                    QDAC.MAX_SWEEP_POINTS, numSteps);
            end
            dwell = QDAC.checkDwell(dwell);
        
            v0 = QDACGetVoltage(obj, ch);                    % [V], the only query before the ramp
        
            % --- one increment = a plain jump (no 1-point STEP sweep) -------------
            if numSteps == 1
                QDACSetVoltage(obj, ch, v);                  % FIXed mode; honours slew limit
                if opts.Wait
                    [tExpected, tTimeout] = obj.estimateRampTime(ch, v0, v, 0);
                    if ~isnan(opts.Timeout), tTimeout = opts.Timeout; end
                    QDACWaitForDC(obj, ch, v, tTimeout, tExpected);
                end
                return
            end
        
            dV    = (v - v0) / numSteps;                     % [V] increment per channel
            vStar = v0 + dV;                                 % [V] first level = SWE:STARt
        
            isDC = strcmp(obj.channelFilter(ch), 'DC');
            chHW = ch(~isDC);
            if ~isempty(chHW)
                cl = QDAC.chanList(chHW);
                b = obj.batch();                             % whole configuration = one TCP send
                obj.writeGrouped('SOUR:SWE:STAR', chHW, vStar(~isDC));
                obj.writeGrouped('SOUR:SWE:STOP', chHW, v(~isDC));
                obj.scpiWrite(sprintf('SOUR:SWE:POIN %d,%s', numSteps, cl));
                obj.scpiWrite(sprintf('SOUR:SWE:DWEL %s,%s', QDAC.fmtNum(dwell), cl));
                obj.scpiWrite(['SOUR:SWE:COUN 1,' cl]);
                obj.scpiWrite(['SOUR:SWE:GEN STEP,' cl]);
                obj.sweepDefaults(cl);                       % DC:DEL 0 (+ SWE:DIR UP)
                obj.startDCSweep(chHW);
                clear b                                      % one send; the sweep starts here
            end
            tStart = tic;
            if any(isDC)
                % softwareRamp already steps k = 1 ... numSteps
                obj.softwareRamp(ch(isDC), v0(isDC), v(isDC), numSteps, ...
                    max(dwell, QDAC.SOFT_RAMP_DWELL));
            end
            obj.channelVoltages(ch) = v;
        
            if opts.Wait
                [tExpected, tTimeout] = obj.estimateRampTime(ch, v0, v, numSteps * dwell);
                if ~isnan(opts.Timeout), tTimeout = opts.Timeout; end
                QDACWaitForDC(obj, ch, v, tTimeout, tExpected - toc(tStart));
            else
                obj.finish('QDACRampVoltage');
            end
        end

        function QDACSmoothRampVoltage(obj, channels, voltages, rampTime, opts)
            % QDACSMOOTHRAMPVOLTAGE  Linear (ANALog) ramp to target in rampTime [s].
            %   Discretised only by the 1 MS/s sample rate and DAC resolution.
            %   Channels in FILTer = DC are stepped from MATLAB instead.
            arguments
                obj
                channels
                voltages
                rampTime     (1,1) double {mustBePositive}
                opts.Wait    (1,1) logical = false
                opts.Timeout (1,1) double = NaN
            end
            [ch, v] = obj.checkChannelsVoltages(channels, voltages);
            rampTime = QDAC.checkDwell(rampTime);

            v0   = QDACGetVoltage(obj, ch);
            isDC = strcmp(obj.channelFilter(ch), 'DC');
            chHW = ch(~isDC);
            if ~isempty(chHW)
                cl = QDAC.chanList(chHW);
                b = obj.batch(); 
                obj.writeGrouped('SOUR:SWE:STAR', chHW, v0(~isDC));
                obj.writeGrouped('SOUR:SWE:STOP', chHW, v(~isDC));
                % Cmd ref: for ANALog set POINts = 1, DWELl = total ramp time.
                obj.scpiWrite(['SOUR:SWE:POIN 1,' cl]);
                obj.scpiWrite(sprintf('SOUR:SWE:DWEL %s,%s', QDAC.fmtNum(rampTime), cl));
                obj.scpiWrite(['SOUR:SWE:COUN 1,' cl]);
                obj.scpiWrite(['SOUR:SWE:GEN ANAL,' cl]);
                obj.sweepDefaults(cl);
                obj.startDCSweep(chHW);
                clear b
            end
            tStart = tic;
            if any(isDC)
                nSoft = max(1, ceil(rampTime / QDAC.SOFT_RAMP_DWELL));
                obj.softwareRamp(ch(isDC), v0(isDC), v(isDC), nSoft, QDAC.SOFT_RAMP_DWELL);
            end
            obj.channelVoltages(ch) = v;

            if opts.Wait
                [tExpected, tTimeout] = obj.estimateRampTime(ch, v0, v, rampTime);
                if ~isnan(opts.Timeout), tTimeout = opts.Timeout; end
                QDACWaitForDC(obj, ch, v, tTimeout, tExpected - toc(tStart));
            else
                obj.finish('QDACSmoothRampVoltage');
            end
        end

        function QDACWaitForDC(obj, channels, targets, timeout, expectedTime)
            % QDACWAITFORDC  Block until every output reads back within
            %   settleTolerance of its target, then put the channels in FIXed
            %   mode (bumpless per cmd ref).
            %   expectedTime [s]: remaining ramp time at the call. That time is
            %   waited first without talking to the instrument (pause() for all
            %   but the last 20 ms, then a busy-wait), so a normal ramp needs
            %   ONE readback query. A SWEep ends on its target value, so the
            %   readback alone shows that it has finished (it may still hold
            %   its last level for up to one dwell; the output is at the target
            %   then). DC mode, SWE:NCL? and slew rates are queried only after
            %   a timeout, for the error message.
            arguments
                obj
                channels
                targets
                timeout      (1,1) double {mustBePositive} = 60
                expectedTime (1,1) double = 0
            end
            [ch, vT] = obj.checkChannelsVoltages(channels, targets);
            t0 = tic;
            QDAC.waitUntil(t0, expectedTime);
            pollInterval = min(0.02, max(1e-3, expectedTime / 20));   % [s]

            while true
                vNow = QDACGetVoltage(obj, ch);
                if all(abs(vNow - vT) <= obj.settleTolerance), break; end

                if toc(t0) > timeout
                    obj.checkErrors('QDACWaitForDC (timeout)');   % configuration error?
                    vNow   = QDACGetVoltage(obj, ch);              % [V]
                    err    = abs(vNow - vT);                       % [V]
                    dcMode = strtrim(obj.queryList('SOUR:DC:MODE?', ch));
                    swept  = strncmpi(dcMode, 'SWE', 3);
                    ncl    = nan(size(ch));                        % NaN = not sweeping
                    if any(swept)
                        ncl(swept) = obj.queryNum('SOUR:SWE:NCL?', ch(swept));
                    end
                    slew = QDACGetSlewRate(obj, ch);               % [V/s]
                    bad  = err > obj.settleTolerance;
                    info = arrayfun(@(k) sprintf( ...
                        ['  ch %2d: target %+.6f V, readback %+.6f V, |err| %.2e V, ' ...
                         'mode %s, NCL %g, HW slew %g V/s (cache %g)'], ...
                        ch(k), vT(k), vNow(k), err(k), dcMode{k}, ncl(k), ...
                        slew(k), obj.channelSlew(ch(k))), ...
                        find(bad), 'UniformOutput', false);
                    error('QDAC:waitTimeout', ...
                        'Channels %s did not settle within %.2f s:\n%s', ...
                        mat2str(ch(bad)), timeout, strjoin(info, '\n'));
                end
                QDAC.waitUntil(tic, pollInterval);
            end
            obj.scpiWrite(['SOUR:DC:MODE FIX,' QDAC.chanList(ch)]);
            obj.finish('QDACWaitForDC');
        end

        function QDACSetAllZero(obj, opts)
            % QDACSETALLZERO  Ramp every non-zero channel to 0 V (DC generator).
            %   'Rate' [V/s] (default 1), 'Wait' (default true).
            %   Waveform generators are NOT touched; use QDACAbortAll first if
            %   any are running.
            arguments
                obj
                opts.Rate (1,1) double {mustBePositive} = 1
                opts.Wait (1,1) logical = true
            end
            ch = 1:obj.numChannels;
            v  = QDACGetVoltage(obj, ch);
            nz = abs(v) > obj.settleTolerance;
            if any(nz)
                T = max(abs(v(nz))) / opts.Rate;
                QDACSmoothRampVoltage(obj, ch(nz), 0, max(T, QDAC.MIN_DWELL), 'Wait', opts.Wait);
            end
            if ~any(nz) || opts.Wait
                QDACSetVoltage(obj, ch, 0);   % clean FIXed 0 V everywhere
            end
        end

        function QDACSetSlewRate(obj, channels, rate)
            % QDACSETSLEWRATE  DC-generator slew-rate limit [V/s]; Inf = none.
            %   Applies to FIXed, SWEep and LIST. Range 0.01 ... 2e7 V/s.
            ch = obj.checkChannels(channels);
            rate = QDAC.expand(rate, numel(ch));
            if any(~(isinf(rate) | (rate >= QDAC.MIN_SLEW & rate <= QDAC.MAX_SLEW)))
                error('QDAC:badSlew', 'Slew rate must be %g ... %g V/s or Inf.', ...
                    QDAC.MIN_SLEW, QDAC.MAX_SLEW);
            end
            clamped = strcmp(obj.channelFilter(ch), 'DC') & rate < QDAC.DC_FILTER_MIN_SLEW;
            if any(clamped)
                warning('QDAC:slewClamped', ...
                    ['Channels %s are in FILTer=DC: the instrument clamps the slew ' ...
                     'rate to >= %g V/s there (query still returns the set value).'], ...
                    mat2str(ch(clamped)), QDAC.DC_FILTER_MIN_SLEW);
            end
            obj.writeGrouped('SOUR:VOLT:SLEW', ch, rate);
            obj.ensureSlewCache();          % never index into an empty cache
            obj.channelSlew(ch) = rate;
            obj.finish('QDACSetSlewRate');
        end

        function rate = QDACGetSlewRate(obj, channels)
            % QDACGETSLEWRATE  DC slew rate [V/s] per channel (Inf = unlimited).
            ch = obj.checkChannels(channels);
            rate = obj.queryNum('SOUR:VOLT:SLEW?', ch);
        end

        function QDACAbortDC(obj, channels)
            % QDACABORTDC  Stop DC SWEep/LIST on the channels. The last DC value
            %   stays. A slew-limited transition still completes (cmd ref).
            ch = obj.checkChannels(channels);
            obj.scpiWrite(['SOUR:DC:ABOR ' QDAC.chanList(ch)]);
            obj.channelVoltages(ch) = QDACGetVoltage(obj, ch);
            obj.finish('QDACAbortDC');
        end

        function QDACAbortAll(obj)
            % QDACABORTALL  Global ABORt: all generators and current sensors.
            obj.scpiWrite('ABOR');
            obj.channelVoltages = QDACGetVoltage(obj, 1:obj.numChannels);
            obj.finish('QDACAbortAll');
        end
    end

    % =====================================================================
    %  LEGACY QUERY METHODS (return char, as before; no side effects now)
    % =====================================================================
    methods
        function querySTB = queryQDACSTB(obj)
            % Returns the status byte register
            querySTB = obj.scpiQuery('*STB?');
        end

        function queryError = queryQDACError(obj)
            % Reads AND clears the error queue.
            queryError = obj.scpiQuery('SYST:ERR:ALL?');
        end

        function qDACClearError(obj)
            % Read the queue once (stops the blinking LED), then *CLS.
            obj.scpiQuery('SYST:ERR:ALL?');
            obj.scpiWrite('*CLS');
        end

        function qDACReset(obj, opts)
            % QDACRESET  *RST. Ramps all outputs to 0 V first, because *RST
            %   steps every channel to 0 V at once. 'Force', true skips the ramp.
            arguments
                obj
                opts.Force (1,1) logical = false
                opts.Rate  (1,1) double {mustBePositive} = 1
            end
            if ~opts.Force
                QDACAbortAll(obj);
                QDACSetAllZero(obj, 'Rate', opts.Rate, 'Wait', true);
            end
            obj.scpiWrite('*RST');
            pause(1);
            obj.scpiQuery('SYST:ERR:ALL?');
            QDACRefresh(obj);
            obj.syncTraceMaps();
        end

        function ip = qDACIPAddress(obj)
            ip = obj.scpiQuery('SYST:COMM:LAN:IPAD?');
        end

        function range = queryQDACRange(obj, channels)
            range = strjoin(obj.queryList('SOUR:RANG?', obj.checkChannels(channels)), ',');
        end

        function lowPassFreq = queryQDACLowPassFreq(obj, channels)
            lowPassFreq = strjoin(obj.queryList('SOUR:FILT?', obj.checkChannels(channels)), ',');
        end

        function DCGeneratorMode = queryQDACDCGenerator(obj, channels)
            DCGeneratorMode = strjoin(obj.queryList('SOUR:DC:MODE?', obj.checkChannels(channels)), ',');
        end

        function voltage = queryQDACVoltage(obj, channels)
            % Comma-separated voltages IN THE ORDER OF 'channels'.
            % (The old version switched channels to FIX as a side effect.)
            voltage = strjoin(obj.queryList('SOUR:VOLT?', obj.checkChannels(channels)), ',');
        end

        function v = queryQDACSweepStartVoltage(obj, channels)
            v = strjoin(obj.queryList('SOUR:SWE:STAR?', obj.checkChannels(channels)), ',');
        end

        function v = queryQDACSweepStopVoltage(obj, channels)
            v = strjoin(obj.queryList('SOUR:SWE:STOP?', obj.checkChannels(channels)), ',');
        end

        function mode = queryQDACSweepMode(obj, channels)
            mode = strjoin(obj.queryList('SOUR:SWE:GEN?', obj.checkChannels(channels)), ',');
        end
    end

    % =====================================================================
    %  LEGACY / LOW-LEVEL SETTERS
    % =====================================================================
    methods
        function setQDACRange(obj, channels, lowORHigh)
            % SETQDACRANGE  0 or 'LOW' -> +/-2 V, 1 or 'HIGH' -> +/-10 V.
            %   Refuses at non-zero output; writes 0 V after the change, as the
            %   operation manual requires.
            ch = obj.checkChannels(channels);
            if isnumeric(lowORHigh) || islogical(lowORHigh)
                if lowORHigh == 0, r = 'LOW'; else, r = 'HIGH'; end
            else
                r = QDAC.normalizeRange(lowORHigh);
                if ~any(strcmp(r, {'LOW','HIGH'}))
                    error('QDAC:badRange', 'Range must be LOW/HIGH or 0/1.');
                end
            end
            v = QDACGetVoltage(obj, ch);
            if any(abs(v) > obj.settleTolerance)
                error('QDAC:rangeAtNonzero', ...
                    'Channels %s are not at 0 V. Ramp to 0 V before changing range.', ...
                    mat2str(ch(abs(v) > obj.settleTolerance)));
            end
            cl = QDAC.chanList(ch);
            obj.scpiWrite(sprintf('SOUR:RANG %s,%s', r, cl));
            obj.scpiWrite(['SOUR:DC:MODE FIX,' cl]);
            obj.scpiWrite(['SOUR:VOLT 0,' cl]);
            obj.channelRange(ch) = {r};
            obj.channelVoltages(ch) = 0;
            obj.finish('setQDACRange');
        end

        function setQDACLowPass(obj, channels, type)
            % SETQDACLOWPASS  'DC' (~10 Hz, 25-bit, FIX only), 'MED' (~10 kHz),
            %   'HIGH' (~300 kHz, default; needed for fast AWG signals).
            %   Switching to or from DC is refused while SOUR:VOLT:TRIG? differs
            %   from SOUR:VOLT? on a channel: firmware 13-1.57 applies a pending
            %   triggered value at the filter switch (manual App. A). The same
            %   check catches a slew-limited transition that is still running.
            ch = obj.checkChannels(channels);
            t = QDAC.normalizeFilter(type);
            if ~any(strcmp(t, {'DC','MED','HIGH'}))
                error('QDAC:badFilter', 'Filter must be DC, MED or HIGH (got "%s").', char(type));
            end
            cur = cellfun(@QDAC.normalizeFilter, obj.queryList('SOUR:FILT?', ch), ...
                'UniformOutput', false);
            sw = ~strcmp(cur, t) & (strcmp(cur, 'DC') | strcmp(t, 'DC'));
            if any(sw)
                chk   = ch(sw);
                vNow  = obj.queryNum('SOUR:VOLT?', chk);
                vTrig = obj.queryNum('SOUR:VOLT:TRIG?', chk);
                bad   = ~(abs(vTrig - vNow) <= obj.settleTolerance);   % NaN counts as bad
                if any(bad)
                    info = arrayfun(@(k) sprintf('  ch %d: output %+.6f V, VOLT:TRIG %+.6f V', ...
                        chk(k), vNow(k), vTrig(k)), find(bad), 'UniformOutput', false);
                    error('QDAC:pendingTrigValue', ...
                        ['Not switching the filter to/from DC: a pending SOUR:VOLT:TRIG value would ' ...
                         'be applied (firmware, manual App. A), or the output is still slewing.\n%s\n' ...
                         'Wait for the slew to end, or write the present value with ' ...
                         'QDACSetVoltage(qdac, ch, v) first.'], strjoin(info, '\n'));
                end
            end
            obj.scpiWrite(sprintf('SOUR:FILT %s,%s', t, QDAC.chanList(ch)));
            obj.channelFilter(ch) = {t};
            if strcmp(t, 'DC')
                fprintf(['QDAC: channels %s in FILTer=DC - sweeps, lists and waveform ' ...
                         'generators unavailable; current sensor time constant ~minutes.\n'], ...
                         mat2str(ch));
            end
            obj.finish('setQDACLowPass');
        end

        function setQDACDCGeneratorMode(obj, channels, type)
            % SETQDACDCGENERATORMODE  'FIX' | 'SWE' | 'LIST'.
            ch = obj.checkChannels(channels);
            t = upper(char(type));
            t = t(1:min(end, 4));
            if strcmp(t, 'FIXE'), t = 'FIX'; end
            if strcmp(t, 'SWEE'), t = 'SWE'; end
            if ~any(strcmp(t, {'FIX','SWE','LIST'}))
                error('QDAC:badMode', 'DC mode must be FIX, SWE or LIST.');
            end
            obj.scpiWrite(sprintf('SOUR:DC:MODE %s,%s', t, QDAC.chanList(ch)));
            obj.finish('setQDACDCGeneratorMode');
        end

        function QDACSetSweepStartVoltage(obj, channels, voltage)
            [ch, v] = obj.checkChannelsVoltages(channels, voltage);
            obj.writeGrouped('SOUR:SWE:STAR', ch, v);
            obj.finish('QDACSetSweepStartVoltage');
        end

        function QDACSetSweepStopVoltage(obj, channels, voltage)
            [ch, v] = obj.checkChannelsVoltages(channels, voltage);
            obj.writeGrouped('SOUR:SWE:STOP', ch, v);
            obj.finish('QDACSetSweepStopVoltage');
        end

        function QDACSetSweepPoints(obj, channels, numSteps)
            % Raw SOUR:SWE:POIN = number of LEVELS including the start value
            % (low-level; QDACRampVoltage's numSteps is POINts - 1).
            ch = obj.checkChannels(channels);
            if numSteps < 1 || numSteps > QDAC.MAX_SWEEP_POINTS || mod(numSteps,1) ~= 0
                error('QDAC:badPoints', 'Sweep points must be an integer 1 ... %d.', QDAC.MAX_SWEEP_POINTS);
            end
            obj.scpiWrite(sprintf('SOUR:SWE:POIN %d,%s', numSteps, QDAC.chanList(ch)));
            obj.finish('QDACSetSweepPoints');
        end

        function QDACSetSweepDwell(obj, channels, dwell)
            ch = obj.checkChannels(channels);
            dwell = QDAC.checkDwell(dwell);
            obj.scpiWrite(sprintf('SOUR:SWE:DWEL %s,%s', QDAC.fmtNum(dwell), QDAC.chanList(ch)));
            obj.finish('QDACSetSweepDwell');
        end

        function QDACSetSweepCount(obj, channels, count)
            % Number of sweep repetitions per trigger; Inf -> INF (the DC
            % generator documents 0 ... 16777215 or INF, not -1).
            ch = obj.checkChannels(channels);
            obj.scpiWrite(sprintf('SOUR:SWE:COUN %s,%s', QDAC.countStr(count, true), QDAC.chanList(ch)));
            obj.finish('QDACSetSweepCount');
        end

        function QDACSetSweepMode(obj, channels, type)
            % 'STEP' (staircase) | 'ANAL' (linear ramp).
            ch = obj.checkChannels(channels);
            t = upper(char(type));
            t = t(1:min(end, 4));
            if ~any(strcmp(t, {'STEP','ANAL'}))
                error('QDAC:badSweepMode', 'Sweep generation must be STEP or ANAL.');
            end
            obj.scpiWrite(sprintf('SOUR:SWE:GEN %s,%s', t, QDAC.chanList(ch)));
            obj.finish('QDACSetSweepMode');
        end

        function QDACStartSweep(obj, channels)
            % Start a configured DC sweep/list immediately (does not change mode).
            ch = obj.checkChannels(channels);
            cl = QDAC.chanList(ch);
            obj.scpiWrite(['SOUR:DC:INIT:CONT OFF,' cl]);
            obj.scpiWrite(['SOUR:DC:TRIG:SOUR IMM,' cl]);
            obj.scpiWrite(['SOUR:DC:INIT ' cl]);
            obj.finish('QDACStartSweep');
        end
    end

    % =====================================================================
    %  CURRENT SENSING
    % =====================================================================
    methods
        function QDACSetCurrentRange(obj, channels, range)
            % QDACSETCURRENTRANGE  'LOW' (+/-200 nA, high resolution, limited
            %   output bandwidth) | 'HIGH' (+/-10 mA, default). Toggles a relay
            %   (30-40 ms per channel, executed one channel after the other);
            %   preferably done at 0 V. Returns when the relays have switched
            %   (*STB? round trip, as in the manual and the QCoDeS driver) plus
            %   one integration time (APERture), so the next reading does not
            %   average over the switching transient. After LOW -> HIGH the
            %   manual advises a few seconds more before precise readings.
            ch = obj.checkChannels(channels);
            r  = QDAC.normalizeRange(range);
            if ~any(strcmp(r, {'LOW','HIGH'}))
                error('QDAC:badCurrentRange', 'Current range must be LOW or HIGH.');
            end
            v = QDACGetVoltage(obj, ch);
            if any(abs(v) > 1e-3)
                warning('QDAC:currentRangeAtNonzero', ...
                    'Switching current range at non-zero voltage on %s: expect a transient.', ...
                    mat2str(ch(abs(v) > 1e-3)));
            end
            obj.scpiWrite(sprintf('SENS:RANG %s,%s', r, QDAC.chanList(ch)));
            obj.scpiQuery('*STB?');                    % returns once all relays have switched
            aper = obj.queryNum('SENS:APER?', ch);
            pause(max([aper(:); 0]) + 3e-3);           % manual 5.4.1: >= 3 ms + APERture
            obj.channelCurrentRange(ch) = {r};
            obj.finish('QDACSetCurrentRange');
        end

        function QDACSetCurrentAperture(obj, channels, aperture)
            % QDACSETCURRENTAPERTURE  Integration time [s], 1/3 ms ... 2 s.
            ch = obj.checkChannels(channels);
            if aperture < QDAC.SENSE_SAMPLE * (1 - 1e-6) || aperture > 2
                error('QDAC:badAperture', 'Aperture must be %.3g ... 2 s.', QDAC.SENSE_SAMPLE);
            end
            obj.scpiWrite(sprintf('SENS:APER %s,%s', QDAC.fmtNum(aperture), QDAC.chanList(ch)));
            obj.finish('QDACSetCurrentAperture');
        end

        function QDACSetCurrentNPLC(obj, channels, nplc)
            % QDACSETCURRENTNPLC  Integration time in power-line cycles (<= 100).
            ch = obj.checkChannels(channels);
            if nplc <= 0 || nplc > 100
                error('QDAC:badNPLC', 'NPLC must be in (0, 100].');
            end
            obj.scpiWrite(sprintf('SENS:NPLC %s,%s', QDAC.fmtNum(nplc), QDAC.chanList(ch)));
            obj.finish('QDACSetCurrentNPLC');
        end

        function I = QDACReadCurrent(obj, channels)
            % QDACREADCURRENT  Present integrated current [A] per channel, in the
            %   order of 'channels'. Uses READ? (sets the sensor trigger to IMM,
            %   aborts ongoing sensor acquisitions). Assumes SENS:COUN = 1.
            %   READ? reports the value integrated over the last APERture; wait
            %   >= 3 ms + APERture after a voltage change (manual 5.4.1).
            ch = obj.checkChannels(channels);
            I  = obj.queryNum('READ?', ch);
            if any(isnan(I))
                error('QDAC:readCurrent', ...
                    ['Could not parse current readings (is SENS:COUN > 1 on some channel? ' ...
                     'QDACCurrentAbort resets it to 1).']);
            end
            I(abs(I) > 1e37) = NaN;   % 9.91e37 = "no measurement" marker
        end

        function R = QDACLeakageMatrix(obj, channels, dV, opts)
            % QDACLEAKAGEMATRIX  Gate-to-gate leakage resistance [Ohm].
            %   Each channel i is raised by dV in turn; the change in current on
            %   every channel j is recorded:  R(i,j) = |dV / dI_j|.
            %   R(i,i) is the total resistance seen by gate i; R(i,j), i~=j, the
            %   i -> j path (gate j holds its voltage through its 50 Ohm output).
            %   Original voltages are restored even on error / Ctrl-C.
            %
            %   'SettleTime' [s] per step (default 3 x aperture + dV/slew + 10 ms)
            %   'NPLC'       integration time for the measurement in power-line
            %                cycles (as the QCoDeS leakage(); default: keep the
            %                present APERture). The previous APERture is restored.
            %   'Plot'       draw the matrix (default true)
            %
            %   The baseline current is re-read after every gate returns to its
            %   voltage, so slow drift does not accumulate along the matrix.
            %   Use small dV (e.g. 10 mV) and the LOW current range for nA-level
            %   resolution. Avoid FILTer = DC (sensor time constant ~minutes).
            arguments
                obj
                channels
                dV                (1,1) double {mustBeNonzero}
                opts.SettleTime   (1,1) double = NaN
                opts.NPLC         double = []
                opts.Plot         (1,1) logical = true
            end
            ch = obj.checkChannels(channels);
            n  = numel(ch);
            v0 = QDACGetVoltage(obj, ch);
            obj.checkChannelsVoltages(ch, v0 + dV);   % range check before touching anything

            if any(strcmp(obj.channelFilter(ch), 'DC'))
                warning('QDAC:leakageDCFilter', ...
                    'FILTer=DC on some channels: current sensor will not settle in time.');
            end
            isHigh = strcmp(obj.channelCurrentRange(ch), 'HIGH');
            if any(isHigh)
                warning('QDAC:leakageHighRange', ...
                    ['Channels %s use the HIGH current range (~10 uA resolution). For leakage ' ...
                     'use LOW, switched at 0 V: QDACSetCurrentRange(qdac, ch, ''LOW'').'], ...
                    mat2str(ch(isHigh)));
            end
            if ~isempty(opts.NPLC)
                if ~isscalar(opts.NPLC) || ~(opts.NPLC > 0 && opts.NPLC <= 100)
                    error('QDAC:badNPLC', 'NPLC must be in (0, 100].');
                end
                aperOld = obj.queryNum('SENS:APER?', ch);
                restoreAper = onCleanup(@() obj.writeGrouped('SENS:APER', ch, aperOld));
                obj.scpiWrite(sprintf('SENS:NPLC %s,%s', QDAC.fmtNum(opts.NPLC), QDAC.chanList(ch)));
            end
            settle = opts.SettleTime;
            if isnan(settle)
                aper  = max(obj.queryNum('SENS:APER?', ch));
                slew  = min(QDACGetSlewRate(obj, ch));
                settle = 3 * aper + abs(dV) / min(slew, QDAC.MAX_SLEW) + 0.01;
            end

            restore = onCleanup(@() QDACSetVoltage(obj, ch, v0)); 
            pause(settle);
            I0 = QDACReadCurrent(obj, ch);
            dI = zeros(n);
            for i = 1:n
                QDACSetVoltage(obj, ch(i), v0(i) + dV);
                pause(settle);
                dI(i, :) = QDACReadCurrent(obj, ch) - I0;
                QDACSetVoltage(obj, ch(i), v0(i));
                pause(settle);
                I0 = QDACReadCurrent(obj, ch);   % fresh baseline for the next gate
            end
            R = abs(dV ./ dI);
            if opts.Plot
                QDAC.plotLeakage(R, ch, dV);
            end
        end
    end

    % =====================================================================
    %  ARBITRARY WAVEFORM GENERATOR AND TRACES
    % =====================================================================
    methods
        function QDACDefineTrace(obj, traceName, nPoints)
            % QDACDEFINETRACE  Allocate a named trace of nPoints samples (1 us
            %   each). nPoints must be even, 4 ... 6,291,456. Max 24 traces.
            QDAC.checkTraceName(traceName);
            if mod(nPoints,1) ~= 0 || nPoints < 4 || nPoints > QDAC.MAX_TRACE_POINTS || mod(nPoints,2) ~= 0
                error('QDAC:badTraceSize', ...
                    'Trace length must be an even integer 4 ... %d (got %g).', ...
                    QDAC.MAX_TRACE_POINTS, nPoints);
            end
            catalog = QDACTraceCatalog(obj);
            if any(strcmp(catalog, traceName))
                error('QDAC:traceExists', ...
                    'Trace "%s" already exists. Use QDACRemoveAllTraces to free memory.', traceName);
            end
            if numel(catalog) >= QDAC.MAX_TRACES
                error('QDAC:tooManyTraces', 'At most %d traces can be defined.', QDAC.MAX_TRACES);
            end
            obj.scpiWrite(sprintf('TRAC:DEF "%s",%d', traceName, nPoints));
            obj.checkErrors('QDACDefineTrace');      % always: memory may be exhausted (-225)
            obj.traceSizes(traceName) = nPoints;
        end

        function QDACUploadTrace(obj, traceName, values)
            % QDACUPLOADTRACE  Upload normalised samples in [-1, 1] to a trace,
            %   defining it first if needed. Each sample lasts 1 us; the AWG
            %   multiplies by its SCALe [V] and adds OFFSet [V].
            %   Data go as an IEEE 488.2 binary block of float32 (little-endian,
            %   as written by the official QCoDeS driver through pyvisa).
            %   The error queue is always checked afterwards (manual advice:
            %   large uploads over LAN can occasionally fail).
            QDAC.checkTraceName(traceName);
            y = double(values(:).');
            if isempty(y) || any(~isfinite(y)) || any(abs(y) > 1)
                error('QDAC:badTraceData', ...
                    'Trace samples must be finite and within [-1, 1]. Normalise and use AWG SCALe.');
            end
            if mod(numel(y), 2) == 1
                y(end+1) = y(end);
                warning('QDAC:oddTrace', 'Odd trace length: last sample duplicated (%d points).', numel(y));
            end

            if isKey(obj.traceSizes, traceName)
                if obj.traceSizes(traceName) ~= numel(y)
                    error('QDAC:traceSizeMismatch', ...
                        'Trace "%s" was defined with %d points, data have %d.', ...
                        traceName, obj.traceSizes(traceName), numel(y));
                end
            else
                if any(strcmp(QDACTraceCatalog(obj), traceName))
                    error('QDAC:traceUnknownSize', ...
                        ['Trace "%s" exists on the instrument but was not defined in this ' ...
                         'session, so its size is unknown. Call QDACRemoveAllTraces first.'], traceName);
                end
                QDACDefineTrace(obj, traceName, numel(y));
            end

            % Long uploads: extend the timeout for the error query that follows.
            oldTimeout = obj.ioGetTimeout();
            obj.ioSetTimeout(max(oldTimeout, 10 + 4 * numel(y) / 1e6));
            restoreTimeout = onCleanup(@() obj.setClientTimeout(oldTimeout)); 

            obj.writeBinaryBlock(sprintf('TRAC:DATA "%s",', traceName), y);
            obj.checkErrors(sprintf('QDACUploadTrace "%s" (%d points)', traceName, numel(y)));
            obj.traceMaxAbs(traceName) = max(abs(y));
        end

        function names = QDACTraceCatalog(obj)
            % QDACTRACECATALOG  Names of all traces in instrument memory.
            resp  = obj.scpiQuery('TRAC:CAT?');
            parts = strtrim(strsplit(resp, ','));
            names = regexprep(parts, '^["\x{201C}\x{201D}]+|["\x{201C}\x{201D}]+$', '');
            names = names(~cellfun(@isempty, names));
        end

        function QDACRemoveAllTraces(obj)
            % QDACREMOVEALLTRACES  Free all trace memory. The instrument refuses
            %   while a trace is assigned (SOUR:AWG:DEF) to any AWG (cmd ref), so
            %   AWGs that have one get an empty assignment (SOUR:AWG:DEF "") first.
            %   AWG:DEF? returns "" for an unassigned AWG (cmd ref); assigning ""
            %   is not documented - verify on your firmware.
            allCh = QDAC.chanList(1:obj.numChannels);
            obj.scpiWrite(['SOUR:AWG:ABOR ' allCh]);
            defs = regexprep(obj.queryList('SOUR:AWG:DEF?', 1:obj.numChannels), ...
                '["\x{201C}\x{201D}\s]', '');
            assigned = find(~cellfun(@isempty, defs));
            if ~isempty(assigned)
                obj.scpiWrite(['SOUR:AWG:DEF "",' QDAC.chanList(assigned)]);
            end
            obj.scpiWrite('TRAC:REM:ALL');
            resp = obj.scpiQuery('SYST:ERR:ALL?');
            if QDAC.errorCode(resp) ~= 0
                obj.scpiWrite(['SOUR:AWG:DEF "",' allCh]);
                obj.scpiWrite('TRAC:REM:ALL');
                resp2 = obj.scpiQuery('SYST:ERR:ALL?');
                if QDAC.errorCode(resp2) ~= 0
                    error('QDAC:removeTraces', ...
                        ['TRAC:REM:ALL failed: %s\nThen: %s\nA trace is probably still ' ...
                         'assigned to an AWG. Power-cycling clears trace memory.'], resp, resp2);
                end
            end
            remove(obj.traceSizes, keys(obj.traceSizes));
            remove(obj.traceMaxAbs, keys(obj.traceMaxAbs));
        end

        function QDACAWGSetup(obj, channels, traceNames, opts)
            % QDACAWGSETUP  Assign traces to AWGs and set their parameters.
            %   traceNames  one name (all channels) or a cellstr, one per channel
            %   'Scale'   [V]  per channel or scalar, -10 ... 10   (default 1)
            %   'Offset'  [V]  added while running                  (default 0)
            %   'Count'        repetitions per trigger, Inf = endless (default 1)
            %   'Slew'    [V/s] AWG slew limit, Inf = none          (default Inf)
            %   'Delay'   [s]  start delay after trigger            (default 0)
            %
            %   The AWG output adds to the DC level. Requires FILTer MED or HIGH;
            %   LOW current range limits the output bandwidth.
            arguments
                obj
                channels
                traceNames
                opts.Scale  double = 1
                opts.Offset double = 0
                opts.Count  double = 1
                opts.Slew   double = Inf
                opts.Delay  double = 0
            end
            ch = obj.checkChannels(channels);
            n  = numel(ch);
            names = cellstr(traceNames);
            if isscalar(names), names = repmat(names, 1, n); end
            if numel(names) ~= n
                error('QDAC:awgNames', 'Give one trace name or one per channel.');
            end
            cellfun(@QDAC.checkTraceName, names);
            scale  = QDAC.expand(opts.Scale,  n);
            offset = QDAC.expand(opts.Offset, n);
            count  = arrayfun(@QDAC.countArg, QDAC.expand(opts.Count, n));
            slew   = QDAC.expand(opts.Slew,   n);
            delay  = QDAC.expand(opts.Delay,  n);
            if any(abs(scale) > 10), error('QDAC:awgScale', 'AWG scale must be within +/-10 V.'); end
            if any(~(isinf(slew) | (slew >= QDAC.MIN_SLEW & slew <= QDAC.MAX_SLEW)))
                error('QDAC:awgSlew', 'AWG slew must be %g ... %g V/s or Inf.', QDAC.MIN_SLEW, QDAC.MAX_SLEW);
            end
            if any(delay < 0 | delay > 3600), error('QDAC:awgDelay', 'Delay must be 0 ... 3600 s.'); end

            isDC = strcmp(obj.channelFilter(ch), 'DC');
            if any(isDC)
                error('QDAC:awgDCFilter', ...
                    'Channels %s are in FILTer=DC; waveform generators need MED or HIGH.', mat2str(ch(isDC)));
            end
            isLowI = strcmp(obj.channelCurrentRange(ch), 'LOW');
            if any(isLowI)
                warning('QDAC:awgLowCurrentRange', ...
                    'Channels %s use the LOW current range: output bandwidth is limited.', mat2str(ch(isLowI)));
            end
            obj.warnIfClipping(ch, names, scale, offset);

            % Changing AWG parameters stops a running AWG anyway; do it explicitly.
            obj.scpiWrite(['SOUR:AWG:ABOR ' QDAC.chanList(ch)]);
            obj.writeGrouped('SOUR:AWG:DEF',  ch, cellfun(@(s) ['"' s '"'], names, 'UniformOutput', false));
            obj.writeGrouped('SOUR:AWG:SCAL', ch, scale);
            obj.writeGrouped('SOUR:AWG:OFFS', ch, offset);
            obj.writeGrouped('SOUR:AWG:COUN', ch, count);
            obj.writeGrouped('SOUR:AWG:SLEW', ch, slew);
            obj.writeGrouped('SOUR:AWG:DEL',  ch, delay);
            obj.finish('QDACAWGSetup');
        end

        function QDACAWGArm(obj, channels, trigger, opts)
            % QDACAWGARM  Make AWGs wait for a trigger (= QDACGenArm(..., 'AWG', ...)).
            %   trigger  internal trigger number (1-14), or 'INTn', 'EXTn'
            %            (rear trigger inputs), 'BUS' (*TRG), 'IMM' (start now)
            %   'Continuous'  re-arm after each run (default false)
            arguments
                obj
                channels
                trigger
                opts.Continuous (1,1) logical = false
                opts.Owner      char = ''
            end
            QDACGenArm(obj, channels, 'AWG', trigger, 'Continuous', opts.Continuous, ...
                'Owner', opts.Owner);
        end

        function QDACAWGStart(obj, channels)
            % QDACAWGSTART  Start the AWGs on all given channels on the same
            %   sample: arm them on internal trigger obj.syncTrigger, then fire it.
            QDACGenStart(obj, channels, 'AWG');
        end

        function QDACAWGAbort(obj, channels)
            QDACGenAbort(obj, channels, 'AWG');
        end

        function n = QDACAWGCyclesLeft(obj, channels)
            % Remaining repetitions (0 = idle or armed-not-triggered, -1 = endless).
            n = QDACGenCyclesLeft(obj, channels, 'AWG');
        end

        function QDACAWGWait(obj, channels, timeout)
            % QDACAWGWAIT  Block until the AWGs on 'channels' have finished.
            arguments
                obj
                channels
                timeout (1,1) double {mustBePositive} = 60
            end
            QDACGenWait(obj, channels, 'AWG', timeout);
        end
    end

    % =====================================================================
    %  GENERATOR TRIGGERING (all five generators of a channel)
    % =====================================================================
    methods
        function QDACGenArm(obj, channels, generator, trigger, opts)
            % QDACGENARM  Make a generator wait for a trigger.
            %   generator  'DC' (SWEep/LIST), 'SINE', 'SQU', 'TRI', 'AWG'
            %   trigger    internal trigger number (1-14), or 'INTn', 'EXTn'
            %              (rear trigger inputs 1-4), 'BUS' (*TRG), 'IMM' (now)
            %   'Continuous'  re-arm after each run (default false). With 'IMM'
            %                 this re-triggers endlessly (cmd ref).
            %   'Owner'       label of a trigger reservation you hold
            %                 (QDACAllocateTrigger): no warning for using it.
            %   For DC LISTs use QDACListArm, which also selects LIST mode.
            arguments
                obj
                channels
                generator
                trigger
                opts.Continuous (1,1) logical = false
                opts.Owner      char = ''
            end
            ch  = obj.checkChannels(channels);
            gen = QDAC.generatorKeyword(generator);
            src = QDAC.triggerSource(trigger);
            if opts.Continuous && strcmp(src, 'IMM')
                warning('QDAC:continuousImm', ...
                    '%s on ch %s: Continuous with IMM re-triggers until aborted.', gen, mat2str(ch));
            end
            obj.warnTriggerUse(src, sprintf('the %s generator on ch %s', gen, mat2str(ch)), opts.Owner);
            obj.armGenerator(ch, gen, src, opts.Continuous);
            obj.finish('QDACGenArm');
        end

        function QDACGenStart(obj, channels, generator)
            % QDACGENSTART  Start one generator on all given channels on the same
            %   sample: arm on internal trigger syncTrigger, then fire it (one
            %   TCP send). generator: 'SINE', 'SQU', 'TRI', 'AWG' (or 'DC').
            ch  = obj.checkChannels(channels);
            gen = QDAC.generatorKeyword(generator);
            obj.warnTriggerUse(sprintf('INT%d', obj.syncTrigger), 'the synchronised start', ...
                QDAC.SYNC_OWNER);
            b = obj.batch();
            obj.armGenerator(ch, gen, sprintf('INT%d', obj.syncTrigger), false);
            obj.scpiWrite(sprintf('TINT %d', obj.syncTrigger));
            clear b
            obj.finish('QDACGenStart');
        end

        function QDACGenAbort(obj, channels, generator)
            % QDACGENABORT  Stop a generator ('DC', 'SINE', 'SQU', 'TRI', 'AWG' or
            %   'ALL') and set its INIT:CONT OFF. The DC value stays; running
            %   SWEeps/LISTs reset to their start; a slew-limited transition
            %   still completes (cmd ref).
            ch = obj.checkChannels(channels);
            if strcmpi(strtrim(char(generator)), 'ALL')
                gen = 'ALL';
            else
                gen = QDAC.generatorKeyword(generator);
            end
            obj.scpiWrite(sprintf('SOUR:%s:ABOR %s', gen, QDAC.chanList(ch)));
            if any(strcmp(gen, {'DC', 'ALL'}))
                obj.channelVoltages(ch) = QDACGetVoltage(obj, ch);
            end
            obj.finish('QDACGenAbort');
        end

        function QDACAbortChannel(obj, channels)
            % QDACABORTCHANNEL  SOUR:ALL:ABOR - stop all five generators on the
            %   channels. Current sensors are not touched.
            QDACGenAbort(obj, channels, 'ALL');
        end

        function n = QDACGenCyclesLeft(obj, channels, generator)
            % QDACGENCYCLESLEFT  NCLeft? per channel: remaining repetitions
            %   including the running one; 0 = idle OR armed-not-yet-triggered;
            %   -1 = endless (also, wrongly, after ABORt of a COUNt = INF run on
            %   firmware 13-1.57, manual App. A).
            %   generator: 'SINE', 'SQU', 'TRI', 'AWG', 'LIST' or 'SWEEP'.
            ch = obj.checkChannels(channels);
            n  = obj.queryNum(QDAC.nclStem(generator), ch);
        end

        function QDACGenWait(obj, channels, generator, timeout)
            % QDACGENWAIT  Block until the generator has finished on all
            %   channels (NCLeft? = 0). Returns at once for a generator that is
            %   armed but not yet triggered (NCLeft? is 0 then, too).
            %   generator: 'SINE', 'SQU', 'TRI', 'AWG', 'LIST' or 'SWEEP'.
            arguments
                obj
                channels
                generator
                timeout (1,1) double {mustBePositive} = 60
            end
            ch   = obj.checkChannels(channels);
            stem = QDAC.nclStem(generator);
            tag  = lower(regexprep(stem, '^SOUR:(\w+):NCL\?$', '$1'));
            t0 = tic;
            while true
                n = obj.queryNum(stem, ch);
                if any(n < 0)
                    error(sprintf('QDAC:%sEndless', tag), ...
                        '%s on ch %s runs endlessly (COUNt = INF); stop it with QDACGenAbort.', ...
                        upper(tag), mat2str(ch(n < 0)));
                end
                if all(n == 0), break; end
                if toc(t0) > timeout
                    error(sprintf('QDAC:%sTimeout', tag), '%s still running after %.1f s.', ...
                        upper(tag), timeout);
                end
                pause(0.01);
            end
            obj.finish('QDACGenWait');
        end
    end

    % =====================================================================
    %  FUNCTION GENERATORS (SINE, SQUARE, TRIANGLE)
    % =====================================================================
    methods
        function QDACFunctionSetup(obj, channels, shape, opts)
            % QDACFUNCTIONSETUP  Configure the sine, square or triangle generator.
            %   QDACFunctionSetup(qdac, ch, 'SINE', 'Frequency', 1e3, 'Span', 0.2)
            %   shape        'SINE' | 'SQUARE' | 'TRIANGLE'
            %   'Frequency'  [Hz]  or  'Period' [s]  (exactly one)
            %   'Span'       [V] peak-to-peak (required)
            %   'Offset'     [V] added while running (default 0)
            %   'Count'      periods per trigger, Inf = endless (default 1)
            %   'DutyCycle'  [%] 1-99, square and triangle (default 50)
            %   'Polarity'   'NORM' | 'INV' (default 'NORM')
            %   'Type'       square only: 'SYMM' | 'POS' | 'NEG' (default 'SYMM')
            %   'Slew'       [V/s] generator slew limit, Inf = none (default Inf)
            %   'Delay'      [s] start delay after the trigger (default 0)
            %   Scalars apply to every channel; vectors give one value per channel.
            %   Start with QDACGenStart(qdac, ch, shape) or arm with QDACGenArm.
            %
            %   Periods are realised in whole microseconds (manual 5.2.2): the
            %   instrument rounds silently and its query returns the requested
            %   value, so other periods are warned about here. Triangles need
            %   >= 4 us and a multiple of 4 us for a clean 50 % shape. The
            %   output adds to the DC level and clips silently; that is warned.
            %   Needs FILTer MED or HIGH.
            arguments
                obj
                channels
                shape
                opts.Frequency double = []
                opts.Period    double = []
                opts.Span      double = []
                opts.Offset    double = 0
                opts.Count     double = 1
                opts.DutyCycle double = 50
                opts.Polarity  (1,:) char {mustBeMember(opts.Polarity, {'NORM','INV'})} = 'NORM'
                opts.Type      (1,:) char {mustBeMember(opts.Type, {'SYMM','POS','NEG'})} = 'SYMM'
                opts.Slew      double = Inf
                opts.Delay     double = 0
            end
            ch  = obj.checkChannels(channels);
            n   = numel(ch);
            gen = QDAC.generatorKeyword(shape);
            if ~any(strcmp(gen, {'SINE', 'SQU', 'TRI'}))
                error('QDAC:badShape', 'shape must be SINE, SQUARE or TRIANGLE (AWG: QDACAWGSetup).');
            end
            if isempty(opts.Frequency) == isempty(opts.Period)
                error('QDAC:funcTiming', 'Give exactly one of ''Frequency'' or ''Period''.');
            end
            if isempty(opts.Span)
                error('QDAC:funcSpan', 'Give ''Span'' (peak-to-peak volts) explicitly.');
            end
            if isempty(opts.Period)
                f = QDAC.expand(opts.Frequency, n);
                T = 1 ./ f;
            else
                T = QDAC.expand(opts.Period, n);
            end
            Tmin = 2e-6;
            if strcmp(gen, 'TRI'), Tmin = 4e-6; end
            if any(~isfinite(T) | T < Tmin * (1 - 1e-9) | T > 3600)
                error('QDAC:funcPeriod', '%s period must be %g us ... 3600 s.', gen, Tmin * 1e6);
            end
            span   = QDAC.expand(opts.Span, n);
            offset = QDAC.expand(opts.Offset, n);
            duty   = QDAC.expand(opts.DutyCycle, n);
            slew   = QDAC.expand(opts.Slew, n);
            delay  = QDAC.expand(opts.Delay, n);
            count  = arrayfun(@(c) QDAC.countStr(c, false), QDAC.expand(opts.Count, n), ...
                'UniformOutput', false);
            if any(duty < 1 | duty > 99), error('QDAC:funcDuty', 'DutyCycle must be 1 ... 99 (percent).'); end
            if any(~(isinf(slew) | (slew >= QDAC.MIN_SLEW & slew <= QDAC.MAX_SLEW)))
                error('QDAC:funcSlew', 'Slew must be %g ... %g V/s or Inf.', QDAC.MIN_SLEW, QDAC.MAX_SLEW);
            end
            if any(delay < 0 | delay > 3600), error('QDAC:funcDelay', 'Delay must be 0 ... 3600 s.'); end
            for k = 1:n
                lim = obj.rangeLimits.(obj.channelRange{ch(k)})(:, ch(k));
                if span(k) < 0 || span(k) > lim(2) - lim(1)
                    error('QDAC:funcSpan', 'ch %d: Span must be 0 ... %g V in the %s range.', ...
                        ch(k), lim(2) - lim(1), obj.channelRange{ch(k)});
                end
            end
            isDC = strcmp(obj.channelFilter(ch), 'DC');
            if any(isDC)
                error('QDAC:funcDCFilter', ...
                    'Channels %s are in FILTer=DC; waveform generators need MED or HIGH.', mat2str(ch(isDC)));
            end
            isLowI = strcmp(obj.channelCurrentRange(ch), 'LOW');
            if any(isLowI)
                warning('QDAC:funcLowCurrentRange', ...
                    'Channels %s use the LOW current range: output bandwidth is limited.', mat2str(ch(isLowI)));
            end

            % --- realisability on the 1 us sample grid ---------------------
            Tus = T * 1e6;
            off = abs(Tus - round(Tus)) > 1e-6;
            if any(off)
                warning('QDAC:funcPeriodRounded', ...
                    ['Periods %s us are not whole microseconds; the instrument plays %s us ' ...
                     '(and reports the requested value).'], mat2str(Tus(off), 6), mat2str(round(Tus(off))));
            end
            if any(strcmp(gen, {'SQU', 'TRI'}))
                firstPart = round(Tus) .* duty / 100;
                odd = abs(firstPart - round(firstPart)) > 1e-6;
                if strcmp(gen, 'TRI')
                    odd = odd | (duty == 50 & mod(round(Tus), 4) ~= 0);
                end
                if any(odd)
                    warning('QDAC:funcShape', ...
                        ['%s on ch %s: period x duty cycle is not a whole number of us (triangle at ' ...
                         '50 %%: period not a multiple of 4 us); the shape is distorted (manual 5.2.2).'], ...
                        gen, mat2str(ch(odd)));
                end
            end

            % --- clipping: DC level + generator excursion vs. range --------
            switch [gen '_' opts.Type]
                case 'SQU_POS', lo = offset;            hi = offset + span;
                case 'SQU_NEG', lo = offset - span;     hi = offset;
                otherwise,      lo = offset - span / 2; hi = offset + span / 2;
            end
            for k = 1:n
                lim = obj.rangeLimits.(obj.channelRange{ch(k)})(:, ch(k));
                vdc = obj.channelVoltages(ch(k));
                if vdc + hi(k) > lim(2) || vdc + lo(k) < lim(1)
                    warning('QDAC:funcClipping', ...
                        ['ch %d: DC %+.3f V + %s [%+.3f, %+.3f] V exceeds range [%g, %g] V; ' ...
                         'the output will clip silently.'], ch(k), vdc, gen, lo(k), hi(k), lim(1), lim(2));
                end
            end

            cl = QDAC.chanList(ch);
            b = obj.batch();
            % Changing a parameter stops a running generator anyway; do it explicitly.
            obj.scpiWrite(sprintf('SOUR:%s:ABOR %s', gen, cl));
            if isempty(opts.Period)
                obj.writeGrouped(sprintf('SOUR:%s:FREQ', gen), ch, f);
            else
                obj.writeGrouped(sprintf('SOUR:%s:PER', gen), ch, T);
            end
            obj.writeGrouped(sprintf('SOUR:%s:SPAN', gen), ch, span);
            obj.writeGrouped(sprintf('SOUR:%s:OFFS', gen), ch, offset);
            obj.writeGrouped(sprintf('SOUR:%s:COUN', gen), ch, count);
            obj.writeGrouped(sprintf('SOUR:%s:SLEW', gen), ch, slew);
            obj.writeGrouped(sprintf('SOUR:%s:DEL', gen), ch, delay);
            obj.scpiWrite(sprintf('SOUR:%s:POL %s,%s', gen, opts.Polarity, cl));
            if any(strcmp(gen, {'SQU', 'TRI'}))
                obj.writeGrouped(sprintf('SOUR:%s:DCYC', gen), ch, duty);
            end
            if strcmp(gen, 'SQU')
                obj.scpiWrite(sprintf('SOUR:SQU:TYP %s,%s', opts.Type, cl));
            end
            clear b
            obj.finish('QDACFunctionSetup');
        end
    end

    % =====================================================================
    %  DC LIST (absolute voltage sequences)
    % =====================================================================
    methods
        function QDACUploadList(obj, channel, values)
            % QDACUPLOADLIST  Load a DC LIST (absolute voltages [V]) on one channel.
            %   Sent as an IEEE 488.2 binary block of little-endian float32 (as
            %   the QCoDeS driver's write_floats), then verified with
            %   SOUR:LIST:POIN?. Values are checked against the channel's present
            %   range (the instrument refuses out-of-range values too). float32
            %   keeps ~7 significant digits: < 1 uV at 10 V, below the 20-bit LSB.
            %   Does not change the DC mode or any LIST setting.
            ch = obj.checkChannels(channel);
            if ~isscalar(ch)
                error('QDAC:listChannel', 'QDACUploadList takes one channel.');
            end
            v = double(values(:).');
            n = numel(v);
            if n < 1 || n > QDAC.MAX_LIST_POINTS
                error('QDAC:listLength', 'A LIST holds 1 ... %d points (got %d).', QDAC.MAX_LIST_POINTS, n);
            end
            if any(~isfinite(v))
                error('QDAC:badVoltage', 'LIST voltages must be finite.');
            end
            lim = obj.rangeLimits.(obj.channelRange{ch})(:, ch);
            if any(v < lim(1) | v > lim(2))
                error('QDAC:voltageRange', ...
                    'ch %d: LIST values span [%+.6f, %+.6f] V, outside the %s range [%g, %g] V.', ...
                    ch, min(v), max(v), obj.channelRange{ch}, lim(1), lim(2));
            end
            oldTimeout = obj.ioGetTimeout();
            obj.ioSetTimeout(max(oldTimeout, 10 + 4 * n / 1e6));
            restoreTimeout = onCleanup(@() obj.setClientTimeout(oldTimeout));
            obj.writeBinaryBlock(sprintf('SOUR%d:LIST:VOLT ', ch), v);
            obj.checkErrors(sprintf('QDACUploadList ch %d (%d points)', ch, n));
            nInst = obj.queryNum('SOUR:LIST:POIN?', ch);
            if nInst ~= n
                error('QDAC:listVerify', 'ch %d: the instrument reports %g LIST points, %d were sent.', ...
                    ch, nInst, n);
            end
        end

        function n = QDACListPoints(obj, channels)
            % QDACLISTPOINTS  Number of points in each channel's LIST (caller order).
            ch = obj.checkChannels(channels);
            n  = obj.queryNum('SOUR:LIST:POIN?', ch);
        end

        function QDACListSetup(obj, channels, V, opts)
            % QDACLISTSETUP  Load and configure DC LISTs (absolute voltages).
            %   V             numel(channels) x N, one row per channel, or a
            %                 vector used for every channel [V]
            %   'Dwell'       [s] per point, 2e-6 ... 36000, whole us (default 1e-3)
            %   'Count'       repetitions per trigger, Inf = endless (default 1)
            %   'Direction'   'UP' | 'DOWN' (play the list backwards; default 'UP')
            %   'TriggerMode' 'AUTO' (a trigger runs the list) | 'STEP' (a trigger
            %                 advances one point) (default 'AUTO')
            %   'Delay'       [s] start delay after the trigger (default 0)
            %   Stops a running DC SWEep/LIST on the channels. The DC mode is left
            %   alone: QDACListArm / QDACListStart select LIST, and the output does
            %   not move before the trigger (cmd ref). Needs FILTer MED or HIGH.
            %   A trigger makes the output jump to the first played value; that
            %   jump is warned about (listJumpWarn) unless a DC slew limit is set.
            arguments
                obj
                channels
                V double
                opts.Dwell       (1,1) double = 1e-3
                opts.Count       (1,1) double = 1
                opts.Direction   (1,:) char {mustBeMember(opts.Direction, {'UP','DOWN'})} = 'UP'
                opts.TriggerMode (1,:) char {mustBeMember(opts.TriggerMode, {'AUTO','STEP'})} = 'AUTO'
                opts.Delay       (1,1) double = 0
            end
            ch = obj.checkChannels(channels);
            n  = numel(ch);
            if isvector(V) && ~(n > 1 && size(V, 1) == n)
                V = repmat(V(:).', n, 1);
            elseif size(V, 1) ~= n
                error('QDAC:listShape', 'V must have one row per channel (%d) or be a vector.', n);
            end
            isDC = strcmp(obj.channelFilter(ch), 'DC');
            if any(isDC)
                error('QDAC:listDCFilter', ...
                    'Channels %s are in FILTer=DC: LISTs need MED or HIGH (manual 5.1.3).', mat2str(ch(isDC)));
            end
            dwell = QDAC.checkDwell(opts.Dwell);
            cnt   = QDAC.countStr(opts.Count, true);
            if opts.Delay < 0 || opts.Delay > 3600
                error('QDAC:listDelay', 'Delay must be 0 ... 3600 s.');
            end
            cl = QDAC.chanList(ch);
            obj.scpiWrite(['SOUR:DC:ABOR ' cl]);
            for k = 1:n
                QDACUploadList(obj, ch(k), V(k, :));
            end
            b = obj.batch();
            obj.scpiWrite(sprintf('SOUR:LIST:DWEL %s,%s', QDAC.fmtNum(dwell), cl));
            obj.scpiWrite(sprintf('SOUR:LIST:COUN %s,%s', cnt, cl));
            obj.scpiWrite(sprintf('SOUR:LIST:DIR %s,%s', opts.Direction, cl));
            obj.scpiWrite(sprintf('SOUR:LIST:TMOD %s,%s', opts.TriggerMode, cl));
            obj.scpiWrite(sprintf('SOUR:DC:DEL %s,%s', QDAC.fmtNum(opts.Delay), cl));
            clear b

            if strcmp(opts.Direction, 'UP'), vFirst = V(:, 1).'; else, vFirst = V(:, end).'; end
            vNow = QDACGetVoltage(obj, ch);
            obj.ensureSlewCache();
            jump = abs(vFirst - vNow);
            bad  = jump > obj.listJumpWarn & ~(obj.channelSlew(ch) < QDAC.MAX_SLEW);
            if any(bad)
                warning('QDAC:listJump', ...
                    ['When triggered, the LIST jumps by %s V on ch %s (no DC slew limit). Ramp to ' ...
                     'the first value first, or start the list at the present voltage.'], ...
                    mat2str(jump(bad), 3), mat2str(ch(bad)));
            end
            obj.finish('QDACListSetup');
        end

        function QDACListArm(obj, channels, trigger, opts)
            % QDACLISTARM  Select LIST mode and wait for a trigger.
            %   trigger  internal trigger number (1-14), 'INTn', 'EXTn', 'BUS',
            %            or 'IMM' (start now)
            %   'Continuous'  re-arm after each run (default false)
            %   'Owner'       label of a trigger reservation you hold
            arguments
                obj
                channels
                trigger
                opts.Continuous (1,1) logical = false
                opts.Owner      char = ''
            end
            ch  = obj.checkChannels(channels);
            src = QDAC.triggerSource(trigger);
            obj.warnTriggerUse(src, sprintf('the LIST on ch %s', mat2str(ch)), opts.Owner);
            b = obj.batch();
            obj.armDCList(ch, src, opts.Continuous);
            clear b
            obj.finish('QDACListArm');
        end

        function QDACListStart(obj, channels)
            % QDACLISTSTART  Start the LISTs on all given channels on the same
            %   sample (arm on syncTrigger + TINT, one TCP send).
            ch = obj.checkChannels(channels);
            obj.warnTriggerUse(sprintf('INT%d', obj.syncTrigger), 'the synchronised start', ...
                QDAC.SYNC_OWNER);
            b = obj.batch();
            obj.armDCList(ch, sprintf('INT%d', obj.syncTrigger), false);
            obj.scpiWrite(sprintf('TINT %d', obj.syncTrigger));
            clear b
            obj.finish('QDACListStart');
        end

        function n = QDACListCyclesLeft(obj, channels)
            n = QDACGenCyclesLeft(obj, channels, 'LIST');
        end

        function QDACListWait(obj, channels, timeout)
            % QDACLISTWAIT  Block until the LISTs have finished; refresh the
            %   cached voltages. The DC generator stays in LIST mode (re-arm with
            %   QDACListArm/QDACListStart; QDACSetVoltage returns to FIXed).
            %   Returns at once for a LIST that is armed but not yet triggered
            %   (LIST:NCL? reads 0 then, too).
            arguments
                obj
                channels
                timeout (1,1) double {mustBePositive} = 60
            end
            ch = obj.checkChannels(channels);
            QDACGenWait(obj, ch, 'LIST', timeout);
            obj.channelVoltages(ch) = QDACGetVoltage(obj, ch);
        end
    end

    % =====================================================================
    %  TRIGGERED CURRENT MEASUREMENT AND TRIGGER BOOKKEEPING
    % =====================================================================
    methods
        function QDACCurrentArm(obj, channels, trigger, opts)
            % QDACCURRENTARM  Take current readings on a trigger instead of now.
            %   trigger       internal trigger number, 'INTn', 'EXTn' or 'BUS'
            %   'Count'       readings per trigger, spaced by APERture (default 1)
            %   'Delay'       [s] from trigger to reading, rounded to 1/3 ms. After
            %                 a voltage step use >= 3 ms + APERture (manual 5.4.1).
            %   'Continuous'  re-arm after every trigger (default true): with a DC
            %                 SSTART marker on the same trigger, one reading per
            %                 LIST step (as the QCoDeS Scan2DDiode example).
            %   'Owner'       label of a trigger reservation you hold
            %   Arming clears the measurement buffer; read it with
            %   QDACCurrentFetch. QDACReadCurrent (READ?) aborts armed sensors,
            %   and needs Count = 1: call QDACCurrentAbort before using it again.
            arguments
                obj
                channels
                trigger
                opts.Count      (1,1) double {mustBeInteger, mustBePositive} = 1
                opts.Delay      (1,1) double {mustBeNonnegative} = 0
                opts.Continuous (1,1) logical = true
                opts.Owner      char = ''
            end
            ch = obj.checkChannels(channels);
            cl = QDAC.chanList(ch);
            if opts.Count > QDAC.MAX_SENSE_COUNT
                error('QDAC:senseCount', 'Count must be 1 ... %d.', QDAC.MAX_SENSE_COUNT);
            end
            if opts.Delay > 3600, error('QDAC:senseDelay', 'Delay must be 0 ... 3600 s.'); end
            src = QDAC.triggerSource(trigger);
            if strcmp(src, 'IMM') && opts.Continuous
                error('QDAC:senseContImm', ...
                    ['Continuous with IMM takes a reading every 1/3 ms until the 65536-point ' ...
                     'buffer overflows. Use a trigger, or ''Continuous'', false.']);
            end
            obj.warnTriggerUse(src, sprintf('the current sensors on ch %s', mat2str(ch)), opts.Owner);
            b = obj.batch();
            obj.scpiWrite(['SENS:ABOR ' cl]);                       % also INIT:CONT OFF
            obj.scpiWrite(sprintf('SENS:COUN %d,%s', opts.Count, cl));
            obj.scpiWrite(sprintf('SENS:DEL %s,%s', QDAC.fmtNum(opts.Delay), cl));
            obj.scpiWrite(sprintf('SENS:TRIG:SOUR %s,%s', src, cl));
            if opts.Continuous
                obj.scpiWrite(['SENS:INIT:CONT ON,' cl]);           % OFF -> ON clears the buffer
            else
                obj.scpiWrite(['SENS:INIT ' cl]);                   % clears the buffer
            end
            clear b
            obj.finish('QDACCurrentArm');
        end

        function [I, nPts] = QDACCurrentFetch(obj, channels, opts)
            % QDACCURRENTFETCH  Readings collected since QDACCurrentArm [A].
            %   I{k}: row vector for channels(k), oldest first ([] if none).
            %   nPts: number of readings per channel when queried.
            %   'Remove'  take them out of the buffer (default true; false
            %             reads with FETCh? and leaves them).
            %   9.91e37 ("no reading") becomes NaN. Empty buffers are not read:
            %   SENS:DATA:REM? and FETCh? raise an error and time out on them
            %   (cmd ref; the QCoDeS driver works around the same).
            arguments
                obj
                channels
                opts.Remove (1,1) logical = true
            end
            ch   = obj.checkChannels(channels);
            nPts = obj.queryNum('SENS:DATA:POIN?', ch);
            I    = cell(1, numel(ch));
            for k = 1:numel(ch)
                if ~(nPts(k) > 0)
                    I{k} = zeros(1, 0);
                    continue
                end
                if opts.Remove
                    resp = obj.scpiQuery(sprintf('SENS%d:DATA:REM? %d', ch(k), nPts(k)));
                else
                    resp = obj.scpiQuery(sprintf('FETC%d?', ch(k)));
                end
                x = QDAC.parseNum(strsplit(resp, ','));
                x(abs(x) > 1e37) = NaN;
                I{k} = x;
            end
        end

        function QDACCurrentAbort(obj, channels)
            % QDACCURRENTABORT  Stop triggered sensing on the channels and set
            %   SENS:COUN back to 1, so QDACReadCurrent works again.
            ch = obj.checkChannels(channels);
            cl = QDAC.chanList(ch);
            b = obj.batch();
            obj.scpiWrite(['SENS:ABOR ' cl]);
            obj.scpiWrite(['SENS:COUN 1,' cl]);
            clear b
            obj.finish('QDACCurrentAbort');
        end

        function n = QDACAllocateTrigger(obj, owner)
            % QDACALLOCATETRIGGER  Reserve the lowest free internal trigger.
            %   Reservations are bookkeeping in this object (the instrument has
            %   none; the QCoDeS driver keeps a similar pool). Arming or marker
            %   commands on a trigger reserved by someone else warn, unless
            %   'Owner' names the holder. syncTrigger is reserved for the
            %   synchronised starts (QDACGenStart, QDACListStart, 'Sync').
            arguments
                obj
                owner (1,:) char
            end
            M = obj.triggerMap();
            for n = 1:QDAC.N_INTERNAL_TRIGGERS
                if ~isKey(M, n)
                    M(n) = owner; %#ok<NASGU>  (containers.Map is a handle)
                    return
                end
            end
            error('QDAC:noFreeTrigger', 'All %d internal triggers are reserved:\n%s', ...
                QDAC.N_INTERNAL_TRIGGERS, obj.triggerTable());
        end

        function QDACReserveTrigger(obj, n, owner)
            % QDACRESERVETRIGGER  Reserve internal trigger n for 'owner'. Error if
            %   another owner holds it; re-reserving your own is a no-op.
            arguments
                obj
                n (1,1) double
                owner (1,:) char
            end
            QDAC.checkInternalTrigger(n);
            M = obj.triggerMap();
            if isKey(M, n) && ~strcmp(M(n), owner)
                error('QDAC:triggerReserved', 'Internal trigger %d is reserved by "%s".', n, M(n));
            end
            M(n) = owner; %#ok<NASGU>
        end

        function QDACReleaseTrigger(obj, n)
            % QDACRELEASETRIGGER  Drop the reservation of internal trigger n.
            QDAC.checkInternalTrigger(n);
            if n == obj.syncTrigger
                error('QDAC:releaseSync', ...
                    'Trigger %d is syncTrigger; assign another number to qdac.syncTrigger instead.', n);
            end
            M = obj.triggerMap();
            if isKey(M, n), remove(M, n); end
        end

        function owner = QDACTriggerOwner(obj, n)
            % QDACTRIGGEROWNER  Holder of internal trigger n ('' if free).
            M = obj.triggerMap();
            if isKey(M, n), owner = M(n); else, owner = ''; end
        end
    end

    % =====================================================================
    %  TRIGGERS AND MARKERS
    % =====================================================================
    methods
        function QDACFireTrigger(obj, n)
            % QDACFIRETRIGGER  Fire internal trigger n (1-14) by software (TINT).
            QDAC.checkInternalTrigger(n);
            obj.scpiWrite(sprintf('TINT %d', n));
            obj.finish('QDACFireTrigger');
        end

        function QDACBusTrigger(obj)
            % QDACBUSTRIGGER  *TRG: starts every generator whose source is BUS.
            obj.scpiWrite('*TRG');
            obj.finish('QDACBusTrigger');
        end

        function QDACSetMarker(obj, channels, generator, marker, n, opts)
            % QDACSETMARKER  Pair a generator marker with internal trigger n
            %   (0 = unpair). generator: 'DC','SINE','SQU','TRI','AWG'.
            %   marker: 'START','END','PSTART','PEND', and for DC 'SSTART','SEND'.
            %   A marker fires its trigger for EVERY generator armed on it:
            %   pairing with a trigger reserved by someone else (e.g. a
            %   ccdShuttle) warns, unless 'Owner' names the holder. Unpair (n = 0)
            %   when done: a forgotten marker keeps firing on later ramps.
            arguments
                obj
                channels
                generator
                marker
                n (1,1) double
                opts.Owner char = ''
            end
            ch  = obj.checkChannels(channels);
            gen = QDAC.generatorKeyword(generator);
            mk  = QDAC.markerKeyword(marker, gen);
            if n ~= 0
                QDAC.checkInternalTrigger(n);
                obj.warnTriggerUse(sprintf('INT%d', n), ...
                    sprintf('the %s %s marker on ch %s', gen, mk, mat2str(ch)), opts.Owner);
            end
            for c = ch   % marker commands take no channel list
                obj.scpiWrite(sprintf('SOUR%d:%s:MARK:%s %d', c, gen, mk, n));
            end
            obj.finish('QDACSetMarker');
        end

        function QDACRouteTriggerOut(obj, port, source, opts)
            % QDACROUTETRIGGEROUT  Configure rear Trigger Out 'port' (1-5).
            %   source: internal trigger number, 'INTn', 'EXTn', 'BUS', 'HOLD'
            %   'Width' [s] (10e-6), 'Polarity' 'NORM'|'INV', 'Delay' [s] (0).
            %   Out 1-3: 0/5 V; Out 4-5: 0/3.3 V.
            arguments
                obj
                port (1,1) double {mustBeInteger, mustBePositive}
                source
                opts.Width    (1,1) double = 10e-6
                opts.Polarity (1,:) char {mustBeMember(opts.Polarity, {'NORM','INV'})} = 'NORM'
                opts.Delay    (1,1) double = 0
            end
            if port > QDAC.N_TRIGGER_OUTPUTS
                error('QDAC:badTrigOut', 'Trigger output must be 1 ... %d.', QDAC.N_TRIGGER_OUTPUTS);
            end
            src = QDAC.triggerSource(source);
            if strcmp(src, 'IMM'), error('QDAC:badTrigOut', 'IMM is not a valid output source.'); end
            % Polarity first: changing it toggles the idle level immediately.
            obj.scpiWrite(sprintf('OUTP:TRIG%d:POL %s',  port, opts.Polarity));
            obj.scpiWrite(sprintf('OUTP:TRIG%d:WIDT %s', port, QDAC.fmtNum(opts.Width)));
            obj.scpiWrite(sprintf('OUTP:TRIG%d:DEL %s',  port, QDAC.fmtNum(opts.Delay)));
            obj.scpiWrite(sprintf('OUTP:TRIG%d:SOUR %s', port, src));
            obj.finish('QDACRouteTriggerOut');
        end
    end

    % =====================================================================
    %  MONITOR PORT AND DIAGNOSTICS
    % =====================================================================
    methods
        function QDACSetMonitor(obj, ch)
            % QDACSETMONITOR  Route the front-panel monitor SMA to channel ch
            %   (0 disconnects). Use a high-impedance input (DMM, 1 MOhm scope);
            %   the manual does not specify the port's output impedance.
            if ~isscalar(ch) || mod(ch,1) ~= 0 || ch < 0 || ch > obj.numChannels
                error('QDAC:badMonitor', 'Monitor channel must be 0 ... %d.', obj.numChannels);
            end
            obj.scpiWrite(sprintf('DIAG:CCH %d', ch));
            obj.monitorChannel = ch;
            obj.finish('QDACSetMonitor');
        end

        function ch = QDACQueryMonitor(obj)
            % QDACQUERYMONITOR  Channel currently routed to the monitor port.
            ch = str2double(obj.scpiQuery('DIAG:CCH?'));
            obj.monitorChannel = ch;
        end

        function T = QDACMonitorScan(obj, channels, opts)
            % QDACMONITORSCAN  Step the monitor port through 'channels'.
            %   For each channel: route the monitor, wait 'Dwell' seconds, read
            %   the DC generator back and, if given, call 'MeasureFcn' (a
            %   function handle returning one value in volts, e.g. a DMM read):
            %       dmmRead = @() str2double(writeread(dmm, "READ?"));
            %       T = QDACMonitorScan(qdac, 1:24, 'MeasureFcn', dmmRead);
            %   Returns a table; 'Plot' draws monitor-minus-readback errors.
            %   The previous monitor routing is restored afterwards.
            arguments
                obj
                channels
                opts.Dwell      (1,1) double {mustBeNonnegative} = 1
                opts.MeasureFcn = []
                opts.Plot       (1,1) logical = true
                opts.Verbose    (1,1) logical = true
            end
            ch   = obj.checkChannels(channels);
            prev = QDACQueryMonitor(obj);
            restore = onCleanup(@() QDACSetMonitor(obj, prev)); 

            n = numel(ch);
            setV = obj.channelVoltages(ch).';
            readbackV = nan(n, 1);
            monitorV  = nan(n, 1);
            for k = 1:n
                QDACSetMonitor(obj, ch(k));
                pause(opts.Dwell);
                readbackV(k) = QDACGetVoltage(obj, ch(k));
                if ~isempty(opts.MeasureFcn)
                    monitorV(k) = opts.MeasureFcn();
                end
                if opts.Verbose
                    fprintf('ch %2d: set %+10.6f V  readback %+10.6f V  monitor %+10.6f V\n', ...
                        ch(k), setV(k), readbackV(k), monitorV(k));
                end
            end
            Channel = ch.';
            T = table(Channel, setV, readbackV, monitorV, monitorV - readbackV, ...
                'VariableNames', {'Channel','SetV','ReadbackV','MonitorV','MonitorMinusReadbackV'});
            if opts.Plot
                QDAC.plotMonitorScan(T);
            end
        end

        function D = QDACDiagnostics(obj, opts)
            % QDACDIAGNOSTICS  Snapshot of instrument state:
            %   identity, error queue (read and cleared), 9 board temperatures,
            %   monitor routing, trace catalog, and per channel: DC mode, ranges,
            %   filter, slew, voltage, current (READ?), AWG trace and cycles left.
            arguments
                obj
                opts.Currents (1,1) logical = true
                opts.Print    (1,1) logical = true
                opts.Plot     (1,1) logical = false
            end
            ch = 1:obj.numChannels;
            D.identifier = obj.identifier;
            D.firmware   = obj.firmware;
            D.errors     = obj.scpiQuery('SYST:ERR:ALL?');
            D.temperatureC = nan(3, 3);   % rows: board (ch 1-8, 9-16, 17-24); cols: left/mid/right
            for b = 1:3
                for s = 1:3
                    D.temperatureC(b, s) = str2double(obj.scpiQuery(sprintf('SYST:TEMP? %d,%d', b, s)));
                end
            end
            D.monitorChannel = QDACQueryMonitor(obj);
            D.traces = QDACTraceCatalog(obj);
            D.triggers = obj.triggerTable();

            Channel   = ch.';
            Mode      = obj.queryList('SOUR:DC:MODE?', ch).';
            DCTrig    = obj.queryList('SOUR:DC:TRIG:SOUR?', ch).';   % armed LISTs show INTn
            Range     = cellfun(@QDAC.normalizeRange,  obj.queryList('SOUR:RANG?', ch), 'UniformOutput', false).';
            Filter    = cellfun(@QDAC.normalizeFilter, obj.queryList('SOUR:FILT?', ch), 'UniformOutput', false).';
            CurrRange = cellfun(@QDAC.normalizeRange,  obj.queryList('SENS:RANG?', ch), 'UniformOutput', false).';
            Slew_Vps  = QDACGetSlewRate(obj, ch).';
            Voltage_V = QDACGetVoltage(obj, ch).';
            if opts.Currents
                Current_A = QDACReadCurrent(obj, ch).';
            else
                Current_A = nan(numel(ch), 1);
            end
            AWGTrace  = regexprep(obj.queryList('SOUR:AWG:DEF?', ch), '"', '').';
            AWGCycles = obj.queryNum('SOUR:AWG:NCL?', ch).';
            D.channels = table(Channel, Mode, DCTrig, Range, Filter, CurrRange, Slew_Vps, ...
                Voltage_V, Current_A, AWGTrace, AWGCycles);

            obj.channelRange  = Range.';
            obj.channelFilter = Filter.';
            obj.channelCurrentRange = CurrRange.';
            obj.channelSlew = Slew_Vps.';

            if opts.Print
                fprintf('\n=== QDAC diagnostics: %s ===\n', D.identifier);
                fprintf('Error queue : %s\n', D.errors);
                fprintf('Monitor     : channel %d\n', D.monitorChannel);
                fprintf('Traces      : %s\n', strjoin(D.traces, ', '));
                fprintf('Reserved INT: %s\n', strrep(D.triggers, sprintf('\n'), '; '));
                fprintf('Board temps : %s degC (max %.1f)\n', ...
                    mat2str(round(D.temperatureC, 1)), max(D.temperatureC(:)));
                disp(D.channels);
            end
            if opts.Plot
                QDAC.plotDiagnostics(D);
            end
        end
    end

    % =====================================================================
    %  LOW-LEVEL SCPI (public for advanced use)
    % =====================================================================
    methods
        function scpiWrite(obj, cmd)
            % SCPIWRITE  Send one SCPI command (no response expected). Inside a
            %   batch scope (obj.batch) the command is queued instead and sent
            %   with the others in one TCP write.
            cmd = char(cmd);
            obj.logCommand(cmd);
            if obj.verbose, fprintf('>> %s\n', cmd); end
            if obj.batchWrites && obj.batchDepth > 0
                obj.pendingWrites{end+1} = cmd;
            else
                obj.ioWriteLine(cmd);
            end
        end

        function flushWrites(obj)
            % FLUSHWRITES  Send all queued commands as LF-separated lines in a
            %   single TCP write (avoids one packet - and possibly one Nagle /
            %   delayed-ACK stall - per command).
            if isempty(obj.pendingWrites), return; end
            payload = [strjoin(obj.pendingWrites, char(10)) char(10)];
            obj.pendingWrites = {};
            obj.ioWriteBytes(uint8(payload));
        end

        function c = batch(obj)
            % BATCH  Start a write batch; returns an onCleanup object. Writes are
            %   queued until the object is cleared, a query is made, or
            %   flushWrites is called:
            %       b = qdac.batch();  ...scpiWrite calls...;  clear b
            obj.batchDepth = obj.batchDepth + 1;
            c = onCleanup(@() obj.endBatch());
        end

        function stats = QDACMeasureLatency(obj, opts)
            % QDACMEASURELATENCY  Communication timing, to locate overhead.
            %   (a) one query round trip (*STB?)
            %   (b) 12 separate writes followed by a query
            %   (c) the same 12 writes sent as one batch, then a query
            %   If (b) >> (a) + small, the link suffers per-packet stalls
            %   (Nagle / delayed ACK) and batching is what helps.
            %   The probe re-writes channel 1's present SWE:COUNt value: no
            %   effect unless a sweep runs on channel 1 - do not run it then.
            arguments
                obj
                opts.N    (1,1) double {mustBeInteger, mustBePositive} = 50
                opts.Plot (1,1) logical = true
            end
            probe = sprintf('SOUR1:SWE:COUN %s', strtrim(obj.scpiQuery('SOUR1:SWE:COUN?')));
            nW = 12;
            tQ = zeros(opts.N, 1); tW = tQ; tB = tQ;
            oldBatch = obj.batchWrites;
            restore = onCleanup(@() obj.setBatchWrites(oldBatch)); 
            for k = 1:opts.N
                t = tic; obj.scpiQuery('*STB?'); tQ(k) = toc(t);
            end
            obj.batchWrites = false;
            for k = 1:opts.N
                t = tic;
                for j = 1:nW, obj.scpiWrite(probe); end
                obj.scpiQuery('*STB?');
                tW(k) = toc(t);
            end
            obj.batchWrites = true;
            for k = 1:opts.N
                t = tic;
                b = obj.batch();
                for j = 1:nW, obj.scpiWrite(probe); end
                clear b
                obj.scpiQuery('*STB?');
                tB(k) = toc(t);
            end
            obj.checkErrors('QDACMeasureLatency');
            stats = struct('queryMs', 1e3 * median(tQ), ...
                           'writes12PlusQueryMs', 1e3 * median(tW), ...
                           'batch12PlusQueryMs', 1e3 * median(tB));
            fprintf(['QDAC latency (median of %d): query %.2f ms | 12 writes + query %.2f ms ' ...
                     '| batched 12 writes + query %.2f ms\n'], opts.N, stats.queryMs, ...
                     stats.writes12PlusQueryMs, stats.batch12PlusQueryMs);
            if opts.Plot
                figure('Name', 'QDAC latency', 'Color', 'w'); hold on;
                data   = 1e3 * [tQ tW tB];
                labels = {'1 query', '12 writes + query', 'batched 12 + query'};
                for g = 1:3
                    x = g + 0.15 * (rand(opts.N, 1) - 0.5);       % jitter
                    plot(x, data(:, g), '.', 'MarkerSize', 10);
                    plot(g + [-0.25 0.25], median(data(:, g)) * [1 1], 'k-', 'LineWidth', 2);
                end
                set(gca, 'XTick', 1:3, 'XTickLabel', labels, 'YScale', 'log');
                xlim([0.5 3.5]); ylabel('Time (ms)'); grid on;
                title('SCPI timing (black bar = median)');
            end
        end

        function resp = scpiQuery(obj, cmd)
            % SCPIQUERY  Send a query and return the response line (char).
            %   Queued batch writes are sent first, preserving command order.
            cmd = char(cmd);
            obj.flushWrites();
            obj.ioFlushInput();
            obj.logCommand(cmd);
            if obj.verbose, fprintf('>> %s\n', cmd); end
            obj.ioWriteLine(cmd);
            resp = obj.ioReadLine();
            if isempty(resp) || ismissing(resp)
                error('QDAC:timeout', ['No response to "%s". If this was a bad command ' ...
                    'the instrument queues an error instead of answering; check ' ...
                    'queryQDACError.'], cmd);
            end
            resp = strtrim(char(resp));
            if obj.verbose, fprintf('<< %s\n', resp); end
        end

        function checkErrors(obj, context)
            % CHECKERRORS  Read (and clear) the error queue; throw if not empty.
            if nargin < 2, context = ''; end
            resp = obj.scpiQuery('SYST:ERR:ALL?');
            if QDAC.errorCode(resp) ~= 0
                recent = obj.scpiLog(max(1, end-9):end);
                error('QDAC:deviceError', 'Instrument error after %s:\n  %s\nRecent SCPI:\n  %s', ...
                    context, resp, strjoin(recent, '\n  '));
            end
        end
    end

    % =====================================================================
    %  PRIVATE HELPERS
    % =====================================================================
    methods (Access = private)
        function armGenerator(obj, ch, gen, src, continuous)
            % INIT:CONT OFF first: CONT ON with IMM would re-trigger at once.
            cl = QDAC.chanList(ch);
            b = obj.batch();
            obj.scpiWrite(sprintf('SOUR:%s:INIT:CONT OFF,%s', gen, cl));
            obj.scpiWrite(sprintf('SOUR:%s:TRIG:SOUR %s,%s', gen, src, cl));
            if continuous
                obj.scpiWrite(sprintf('SOUR:%s:INIT:CONT ON,%s', gen, cl));
            else
                obj.scpiWrite(sprintf('SOUR:%s:INIT %s', gen, cl));
            end
            clear b
        end

        function armDCList(obj, ch, src, continuous)
            % Trigger source before LIST mode before INIT; LIST mode does not
            % move the output until the trigger (cmd ref, DC:MODE notes).
            cl = QDAC.chanList(ch);
            obj.scpiWrite(['SOUR:DC:INIT:CONT OFF,' cl]);
            obj.scpiWrite(sprintf('SOUR:DC:TRIG:SOUR %s,%s', src, cl));
            obj.scpiWrite(['SOUR:DC:MODE LIST,' cl]);
            if continuous
                obj.scpiWrite(['SOUR:DC:INIT:CONT ON,' cl]);
            else
                obj.scpiWrite(['SOUR:DC:INIT ' cl]);
            end
        end

        function sweepDefaults(obj, cl)
            % Settings a ramp relies on but does not otherwise write: no start
            % delay left by another program (QCoDeS writes DC:DEL for every
            % sweep), and optionally an explicit UP direction.
            obj.scpiWrite(['SOUR:DC:DEL 0,' cl]);
            if obj.forceSweepUp
                obj.scpiWrite(['SOUR:SWE:DIR UP,' cl]);
            end
        end

        function syncSetVoltage(obj, ch, v)
            % FIXed-mode values via SOUR:VOLT:TRIG, applied by one TINT.
            isDC = strcmp(obj.channelFilter(ch), 'DC');
            if any(isDC)
                error('QDAC:syncDCFilter', ...
                    ['Channels %s are in FILTer=DC, where triggered DC values do not work ' ...
                     '(manual App. A). Use MED/HIGH, or set them without ''Sync''.'], mat2str(ch(isDC)));
            end
            obj.warnTriggerUse(sprintf('INT%d', obj.syncTrigger), 'the synchronised DC update', ...
                QDAC.SYNC_OWNER);
            cl  = QDAC.chanList(ch);
            src = sprintf('INT%d', obj.syncTrigger);
            % Built completely before anything is queued: a failure between
            % SOUR:VOLT:TRIG and TINT must not leave untriggered values behind
            % (they would be applied at the next filter switch, App. A).
            cmds = [{['SOUR:DC:ABOR ' cl], ['SOUR:DC:MODE FIX,' cl], ...
                     sprintf('SOUR:DC:TRIG:SOUR %s,%s', src, cl)}, ...
                    QDAC.groupedCommands('SOUR:VOLT:TRIG', ch, v), ...
                    {['SOUR:DC:INIT ' cl], sprintf('TINT %d', obj.syncTrigger), ...
                     ['SOUR:DC:TRIG:SOUR IMM,' cl]}];
            b = obj.batch();
            for k = 1:numel(cmds), obj.scpiWrite(cmds{k}); end
            clear b
        end

        function M = triggerMap(obj)
            % Reservation map; created lazily (objects from older class
            % versions get [] for new properties). Keeps syncTrigger reserved.
            if isempty(obj.triggerOwners) || ~isa(obj.triggerOwners, 'containers.Map')
                obj.triggerOwners = containers.Map('KeyType', 'double', 'ValueType', 'char');
            end
            M = obj.triggerOwners;
            k = cell2mat(keys(M));
            for j = k(:).'
                if strcmp(M(j), QDAC.SYNC_OWNER) && j ~= obj.syncTrigger, remove(M, j); end
            end
            if ~isKey(M, obj.syncTrigger)
                M(obj.syncTrigger) = QDAC.SYNC_OWNER;
            elseif ~strcmp(M(obj.syncTrigger), QDAC.SYNC_OWNER)
                warning('QDAC:syncTriggerTaken', ...
                    'syncTrigger %d is also reserved by "%s".', obj.syncTrigger, M(obj.syncTrigger));
            end
        end

        function t = triggerTable(obj)
            M = obj.triggerMap();
            k = sort(cell2mat(keys(M)));
            t = strjoin(arrayfun(@(j) sprintf('INT%d: %s', j, M(j)), k, 'UniformOutput', false), ...
                sprintf('\n'));
        end

        function warnTriggerUse(obj, src, what, owner)
            % Warn when an internal trigger held by another owner is used.
            tok = regexp(src, '^INT(\d+)$', 'tokens', 'once');
            if isempty(tok), return; end
            n = str2double(tok{1});
            holder = QDACTriggerOwner(obj, n);
            if ~isempty(holder) && ~strcmp(holder, owner)
                warning('QDAC:triggerShared', ...
                    ['Internal trigger %d is reserved by "%s"; %s will respond to it as well ' ...
                     '(every source of that trigger starts both). QDACAllocateTrigger gives a ' ...
                     'free one; pass ''Owner'' if the reservation is yours.'], n, holder, what);
            end
        end

        function ensureSlewCache(obj)
            % Fill channelSlew from the instrument if it is missing or the
            % wrong size. Happens for objects created before the property
            % existed: MATLAB adds new properties to live objects as [] when
            % the class file changes.
            if numel(obj.channelSlew) ~= obj.numChannels || any(isnan(obj.channelSlew))
                obj.channelSlew = QDACGetSlewRate(obj, 1:obj.numChannels);
            end
        end

        function setBatchWrites(obj, v)
            obj.batchWrites = v;
        end

        function endBatch(obj)
            obj.batchDepth = max(0, obj.batchDepth - 1);
            if obj.batchDepth == 0, obj.flushWrites(); end
        end

        function setClientTimeout(obj, t)
            if ~isempty(obj.client), obj.ioSetTimeout(t); end
        end

        % ---------------- transport: all I/O on obj.client ----------------
        % ioJava true: obj.client is a java.net.Socket (jOut / jReader hold
        % its streams); otherwise a tcpclient or serialport, used as before.
        % Objects created before these properties existed hold a tcpclient
        % and have ioJava = false or [] (both false in 'if'), so they keep
        % using the tcpclient branch.

        function ioOpenJava(obj, address, port, timeout, connectTimeout)
            % Connect a java.net.Socket (Nagle off). The reader decodes
            % ISO-8859-1, i.e. one char per byte.
            try
                s = java.net.Socket();
            catch ME
                error('QDAC:noJava', 'Java is not available in this MATLAB session (%s).', ...
                    obj.javaErrorText(ME));
            end
            try
                s.connect(java.net.InetSocketAddress(address, port), ...
                    int32(max(1, round(1000 * connectTimeout))));
                s.setTcpNoDelay(true);
                s.setSoTimeout(int32(max(1, round(1000 * timeout))));
                out = s.getOutputStream();
                rdr = java.io.BufferedReader(java.io.InputStreamReader( ...
                    s.getInputStream(), 'ISO-8859-1'));
            catch ME
                try
                    s.close();
                catch
                end
                error('QDAC:javaSocket', '%s', obj.javaErrorText(ME));
            end
            obj.client    = s;
            obj.jOut      = out;
            obj.jReader   = rdr;
            obj.ioJava    = true;
            obj.transport = 'java';
        end

        function ioWriteLine(obj, cmd)
            % Send cmd + LF.
            if obj.ioJava
                obj.ioWriteBytes([uint8(char(cmd)) uint8(10)]);
            else
                writeline(obj.client, cmd);
            end
        end

        function ioWriteBytes(obj, bytes)
            % Send a uint8 row vector as it is (bytes > 127 included).
            if obj.ioJava
                try
                    obj.jOut.write(typecast(bytes, 'int8'));
                    obj.jOut.flush();
                catch ME
                    obj.ioJavaError(ME, 'write');
                end
            else
                write(obj.client, bytes, "uint8");
            end
        end

        function resp = ioReadLine(obj)
            % One response line without its terminator, as a string; [] on
            % timeout (as readline returns). End of stream or a socket error
            % throws QDAC:linkError.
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
                % Java null arrives as [] (numeric): the instrument closed the link.
                if isnumeric(line)
                    error('QDAC:linkError', ...
                        'The connection to %s was closed by the instrument.', obj.IPAddress);
                end
                resp = string(char(line));
            else
                resp = readline(obj.client);
            end
        end

        function ioFlushInput(obj)
            % Discard unread input.
            if obj.ioJava
                try
                    n = 0;
                    while obj.jReader.ready() && n < 1e6
                        obj.jReader.read();
                        n = n + 1;
                    end
                catch ME
                    obj.ioJavaError(ME, 'flush');
                end
            else
                flush(obj.client, "input");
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

        function ioSetTimeout(obj, t)
            % Read timeout [s]. For the Java socket it applies to each
            % blocking read of the socket.
            if obj.ioJava
                obj.client.setSoTimeout(int32(max(1, round(1000 * t))));
            else
                obj.client.Timeout = t;
            end
        end

        function ioClose(obj)
            % Release the connection. A tcpclient / serialport closes when
            % its last reference goes (as before); the socket is closed here.
            if isequal(obj.ioJava, true) && ~isempty(obj.client)
                try
                    obj.client.close();
                catch
                end
            end
            obj.client  = [];
            obj.jOut    = [];
            obj.jReader = [];
        end

        function ioJavaError(obj, ME, what)
            % Re-throw a Java I/O exception as QDAC:linkError.
            error('QDAC:linkError', 'Socket %s to %s failed: %s', ...
                what, obj.IPAddress, obj.javaErrorText(ME));
        end

        function txt = javaErrorText(~, ME)
            % The "java....Exception: ..." line of a Java error, else the message.
            txt = ME.message;
            tok = regexp(txt, '(java\.[\w\.$]*(Exception|Error)[^\r\n]*)', 'tokens', 'once');
            if ~isempty(tok), txt = tok{1}; end
        end

        function finish(obj, context)
            if obj.autoCheckErrors
                obj.checkErrors(context);
            end
        end

        function logCommand(obj, cmd)
            obj.scpiLog{end+1} = cmd;
            if numel(obj.scpiLog) > QDAC.SCPI_LOG_LENGTH
                obj.scpiLog = obj.scpiLog(end-QDAC.SCPI_LOG_LENGTH+1:end);
            end
        end

        function writeGrouped(obj, stem, channels, values)
            % One command per distinct value, with a channel list.
            % 'values' is numeric or a cellstr, scalar or one per channel.
            cmds = QDAC.groupedCommands(stem, channels, values);
            for k = 1:numel(cmds)
                obj.scpiWrite(cmds{k});
            end
        end

        function out = queryList(obj, stem, channels)
            % Query a per-channel value; returns a 1 x n cellstr in the order
            % of 'channels'. The list is sent sorted, so the reply order is
            % unambiguous; falls back to per-channel queries if the reply does
            % not split into one item per channel.
            [sortedCh, ~, back] = unique(channels);
            resp  = obj.scpiQuery(sprintf('%s %s', stem, QDAC.chanList(sortedCh)));
            parts = strtrim(strsplit(resp, ','));
            if numel(parts) ~= numel(sortedCh)
                parts = arrayfun(@(c) obj.scpiQuery(sprintf('%s %s', stem, QDAC.chanList(c))), ...
                    sortedCh, 'UniformOutput', false);
            end
            out = reshape(parts(back), 1, []);
        end

        function v = queryNum(obj, stem, channels)
            v = QDAC.parseNum(obj.queryList(stem, channels));
        end

        function writeBinaryBlock(obj, prefix, values)
            % prefix + IEEE 488.2 definite-length block of float32 + LF.
            payload = typecast(single(values(:).'), 'uint8');
            [~, ~, endian] = computer;
            if endian == 'B'   % big-endian host: swap to little-endian
                payload = typecast(swapbytes(single(values(:).')), 'uint8');
            end
            lenStr = sprintf('%d', numel(payload));
            header = sprintf('#%d%s', numel(lenStr), lenStr);
            obj.flushWrites();
            obj.logCommand(sprintf('%s%s<%d float32>', prefix, header, numel(values)));
            if obj.verbose, fprintf('>> %s%s<%d float32>\n', prefix, header, numel(values)); end
            obj.ioWriteBytes([uint8([prefix header]) payload uint8(10)]);
        end

        function startDCSweep(obj, ch)
            cl = QDAC.chanList(ch);
            obj.scpiWrite(['SOUR:DC:INIT:CONT OFF,' cl]);
            obj.scpiWrite(['SOUR:DC:TRIG:SOUR IMM,' cl]);
            obj.scpiWrite(['SOUR:DC:MODE SWE,' cl]);   % bumpless (cmd ref)
            obj.scpiWrite(['SOUR:DC:INIT ' cl]);
        end

        function softwareRamp(obj, ch, v0, vT, numSteps, dwell)
            % MATLAB-stepped linear ramp in FIXed mode (used for FILTer = DC):
            % numSteps equal increments from v0 to vT, one TCP write per step.
            obj.scpiWrite(['SOUR:DC:MODE FIX,' QDAC.chanList(ch)]);
            for k = 1:numSteps
                vk = v0 + (vT - v0) * k / numSteps;
                b = obj.batch(); 
                obj.writeGrouped('SOUR:VOLT', ch, vk);
                clear b
                pause(dwell);
            end
        end

        function [tExpected, tTimeout] = estimateRampTime(obj, ch, v0, vT, programmedTime)
            % From cached slew rates - no instrument queries (except once, if
            % the cache is missing, e.g. for an object created by an older
            % version of this class).
            % tExpected: when the outputs should be at target;
            % tTimeout : generous limit, 2 x tExpected + 2 s.
            obj.ensureSlewCache();
            slew  = min(obj.channelSlew(ch), QDAC.MAX_SLEW);
            tSlew = max(abs(vT - v0) ./ slew);
            tExpected = max(programmedTime, tSlew);
            tTimeout  = 2 * (programmedTime + tSlew) + 2;
        end

        function warnIfClipping(obj, ch, names, scale, offset)
            % Expected peak |V_DC + offset| + |scale| * max|trace| vs. range.
            for k = 1:numel(ch)
                if ~isKey(obj.traceMaxAbs, names{k}), continue; end
                vdc  = obj.channelVoltages(ch(k)) + offset(k);
                amp  = abs(scale(k)) * obj.traceMaxAbs(names{k});
                lim  = obj.rangeLimits.(obj.channelRange{ch(k)})(:, ch(k));
                if vdc + amp > lim(2) || vdc - amp < lim(1)
                    warning('QDAC:awgClipping', ...
                        ['ch %d: DC %+.3f V + AWG peak %.3f V exceeds range [%g, %g] V; ' ...
                         'the output will clip silently.'], ch(k), vdc, amp, lim(1), lim(2));
                end
            end
        end

        function syncTraceMaps(obj)
            % Drop locally known traces that are no longer on the instrument.
            onInstr = QDACTraceCatalog(obj);
            k = keys(obj.traceSizes);
            gone = k(~ismember(k, onInstr));
            if ~isempty(gone)
                remove(obj.traceSizes, gone);
                remove(obj.traceMaxAbs, gone(isKey(obj.traceMaxAbs, gone)));
            end
        end

        function ch = checkChannels(obj, ch)
            if ~isnumeric(ch) || isempty(ch) || any(mod(ch(:), 1) ~= 0) || ...
                    any(ch(:) < 1) || any(ch(:) > obj.numChannels)
                error('QDAC:badChannel', 'Channels must be integers 1 ... %d.', obj.numChannels);
            end
            ch = double(ch(:).');
            if numel(unique(ch)) ~= numel(ch)
                error('QDAC:duplicateChannel', 'Channel list contains duplicates: %s.', mat2str(ch));
            end
        end

        function [ch, v] = checkChannelsVoltages(obj, ch, v)
            ch = obj.checkChannels(ch);
            v  = QDAC.expand(v, numel(ch));
            if any(~isfinite(v))
                error('QDAC:badVoltage', 'Voltages must be finite.');
            end
            for k = 1:numel(ch)
                lim = obj.rangeLimits.(obj.channelRange{ch(k)})(:, ch(k));
                if v(k) < lim(1) || v(k) > lim(2)
                    error('QDAC:voltageRange', ...
                        'ch %d: %+.6f V is outside the %s range [%g, %g] V.', ...
                        ch(k), v(k), obj.channelRange{ch(k)}, lim(1), lim(2));
                end
            end
        end
    end

    % =====================================================================
    %  STATIC HELPERS (formatting, parsing, validation, plotting)
    % =====================================================================
    methods (Static)
        function s = chanList(ch)
            % CHANLIST  [1 2 3 7] -> '(@1:3,7)'. Sorted, consecutive runs compressed.
            ch = sort(ch(:).');
            parts = {};
            i = 1;
            while i <= numel(ch)
                j = i;
                while j < numel(ch) && ch(j+1) == ch(j) + 1, j = j + 1; end
                if j > i
                    parts{end+1} = sprintf('%d:%d', ch(i), ch(j)); %#ok<AGROW>
                else
                    parts{end+1} = sprintf('%d', ch(i)); %#ok<AGROW>
                end
                i = j + 1;
            end
            s = ['(@' strjoin(parts, ',') ')'];
        end

        function s = fmtNum(v)
            % FMTNUM  9 significant digits (num2str kept only ~5: up to 50 uV error).
            if isinf(v)
                s = 'INF';
            else
                s = sprintf('%.9g', v);
            end
        end

        function v = parseNum(c)
            % PARSENUM  cellstr -> double row; 'INF' -> Inf.
            c = regexprep(cellstr(c), '^\s*\+?inf(inity)?\s*$', 'Inf', 'ignorecase');
            c = regexprep(c, '^\s*-inf(inity)?\s*$', '-Inf', 'ignorecase');
            v = reshape(str2double(c), 1, []);
        end

        function code = errorCode(resp)
            code = str2double(strtok(char(resp), ','));
            if isnan(code), code = -1; end
        end

        function x = expand(x, n)
            x = double(x(:).');
            if isscalar(x), x = repmat(x, 1, n); end
            if numel(x) ~= n
                error('QDAC:sizeMismatch', 'Expected a scalar or %d values, got %d.', n, numel(x));
            end
        end

        function waitUntil(t0, T)
            % WAITUNTIL  Return when toc(t0) >= T [s]. pause() for all but the
            %   last 20 ms (MATLAB stays responsive on long waits), then a
            %   busy-wait: pause() resolution on Windows is ~15 ms.
            rest = T - toc(t0);
            if rest > 0.02
                pause(rest - 0.02);
            end
            while toc(t0) < T
            end
        end

        function d = checkDwell(d)
            % Dwell / ramp time: 2 us ... 36000 s, rounded to whole microseconds
            % (non-integer multiples give uneven steps, cmd ref).
            if ~isscalar(d) || ~isfinite(d) || d < QDAC.MIN_DWELL || d > QDAC.MAX_DWELL
                error('QDAC:badDwell', 'Dwell must be %g ... %g s (got %g).', ...
                    QDAC.MIN_DWELL, QDAC.MAX_DWELL, d);
            end
            d = round(d / QDAC.SAMPLE_PERIOD) * QDAC.SAMPLE_PERIOD;
        end

        function c = countArg(c)
            if isinf(c) || c == -1
                c = -1;
            elseif c < 1 || mod(c, 1) ~= 0 || c > 16777215
                error('QDAC:badCount', 'Count must be an integer 1 ... 16777215 or Inf.');
            end
        end

        function s = countStr(c, isDC)
            % COUNTSTR  Repetition count as SCPI text. Endless is INF for the DC
            %   generator (SWEep/LIST: 0 ... 2^24-1 or INF) and -1 for the
            %   waveform generators, as each is documented.
            c = QDAC.countArg(c);
            if c == -1 && isDC
                s = 'INF';
            else
                s = sprintf('%d', c);
            end
        end

        function cmds = groupedCommands(stem, channels, values)
            % One SCPI command per distinct value, each with its channel list.
            if isnumeric(values)
                values = QDAC.expand(values, numel(channels));
                strs = arrayfun(@QDAC.fmtNum, values, 'UniformOutput', false);
            else
                strs = cellstr(values);
                if isscalar(strs), strs = repmat(strs, 1, numel(channels)); end
            end
            [u, ~, idx] = unique(strs);
            cmds = cell(1, numel(u));
            for k = 1:numel(u)
                cmds{k} = sprintf('%s %s,%s', stem, u{k}, QDAC.chanList(channels(idx == k)));
            end
        end

        function stem = nclStem(generator)
            % NCLeft? query for a generator; the DC generator needs SWEEP or LIST.
            g = upper(strtrim(char(generator)));
            switch g
                case 'LIST'
                    stem = 'SOUR:LIST:NCL?';
                case {'SWE', 'SWEEP'}
                    stem = 'SOUR:SWE:NCL?';
                case 'DC'
                    error('QDAC:badGenerator', 'For the DC generator give ''LIST'' or ''SWEEP''.');
                otherwise
                    stem = sprintf('SOUR:%s:NCL?', QDAC.generatorKeyword(g));
            end
        end

        function n = connectionCount(key, delta)
            % Open QDAC connections per address in this MATLAB session.
            persistent M
            if isempty(M), M = containers.Map('KeyType', 'char', 'ValueType', 'double'); end
            if ~isKey(M, key), M(key) = 0; end
            M(key) = max(0, M(key) + delta);
            n = M(key);
        end

        function r = normalizeRange(r)
            r = upper(strtrim(char(r)));
            if startsWith(r, 'LOW'), r = 'LOW'; elseif startsWith(r, 'HIGH'), r = 'HIGH'; end
        end

        function f = normalizeFilter(f)
            f = upper(strtrim(char(f)));
            if startsWith(f, 'DC'), f = 'DC';
            elseif startsWith(f, 'MED'), f = 'MED';
            elseif startsWith(f, 'HIGH'), f = 'HIGH';
            end
        end

        function checkTraceName(s)
            if ~(ischar(s) || isstring(s)) || isempty(char(s)) || ...
                    numel(char(s)) > QDAC.MAX_TRACE_NAME || ...
                    isempty(regexp(char(s), '^[A-Za-z0-9_\-]+$', 'once'))
                error('QDAC:badTraceName', ...
                    'Trace names: 1-%d characters from A-Z a-z 0-9 _ - (got "%s").', ...
                    QDAC.MAX_TRACE_NAME, char(s));
            end
        end

        function checkInternalTrigger(n)
            if ~isscalar(n) || mod(n,1) ~= 0 || n < 1 || n > QDAC.N_INTERNAL_TRIGGERS
                error('QDAC:badTrigger', 'Internal trigger must be 1 ... %d.', QDAC.N_INTERNAL_TRIGGERS);
            end
        end

        function src = triggerSource(t)
            % Number -> 'INTn'; accepts IMM, BUS, HOLD, INTn, EXTn (case-insensitive).
            if isnumeric(t)
                QDAC.checkInternalTrigger(t);
                src = sprintf('INT%d', t);
                return
            end
            src = upper(strtrim(char(t)));
            tok = regexp(src, '^(IMM|BUS|HOLD)$|^INT(\d+)$|^EXT(\d)$', 'tokens', 'once');
            if isempty(tok)
                error('QDAC:badTriggerSource', 'Trigger source "%s" not recognised.', src);
            end
            if startsWith(src, 'INT'), QDAC.checkInternalTrigger(str2double(src(4:end))); end
            if startsWith(src, 'EXT') && ~any(str2double(src(4:end)) == 1:4)
                error('QDAC:badTriggerSource', 'External trigger inputs are EXT1 ... EXT4.');
            end
        end

        function g = generatorKeyword(g)
            g = strtrim(char(g));
            map = {'DC','DC'; 'SIN','SINE'; 'SINE','SINE'; 'SQU','SQU'; 'SQUARE','SQU'; ...
                   'TRI','TRI'; 'TRIANGLE','TRI'; 'AWG','AWG'};
            k = find(strcmpi(map(:,1), g), 1);
            if isempty(k), error('QDAC:badGenerator', 'Generator must be DC, SINE, SQU, TRI or AWG.'); end
            g = map{k, 2};
        end

        function m = markerKeyword(m, gen)
            m = strtrim(char(m));
            map = {'START','STAR'; 'STAR','STAR'; 'END','END'; 'PSTART','PST'; 'PST','PST'; ...
                   'PEND','PEND'; 'SSTART','SST'; 'SST','SST'; 'SEND','SEND'};
            k = find(strcmpi(map(:,1), m), 1);
            if isempty(k), error('QDAC:badMarker', 'Unknown marker "%s".', m); end
            m = map{k, 2};
            if any(strcmp(m, {'SST','SEND'})) && ~strcmp(gen, 'DC')
                error('QDAC:badMarker', 'SSTART/SEND markers exist only for the DC generator.');
            end
        end

        % ---------------------------- plotting ------------------------------
        function fig = plotLeakage(R, channels, dV)
            % PLOTLEAKAGE  log10 resistance map; row = driven gate, col = sensed gate.
            fig = figure('Name', 'QDAC leakage matrix', 'Color', 'w');
            L = log10(R);
            L(~isfinite(L)) = NaN;
            imagesc(L, 'AlphaData', ~isnan(L));
            axis image;
            set(gca, 'XTick', 1:numel(channels), 'XTickLabel', channels, ...
                     'YTick', 1:numel(channels), 'YTickLabel', channels, 'Color', [0.85 0.85 0.85]);
            xlabel('Sensed channel j');
            ylabel('Driven channel i');
            cb = colorbar;
            cb.Label.String = 'log_{10}(R_{ij} / \Omega)';
            colormap(parula);
            title(sprintf('Leakage matrix, \\DeltaV = %g mV  (grey: no measurable \\DeltaI)', dV * 1e3));
        end

        function fig = plotMonitorScan(T)
            % PLOTMONITORSCAN  Readback vs. set (and monitor vs. readback if measured).
            fig = figure('Name', 'QDAC monitor scan', 'Color', 'w');
            tiledlayout(2, 1, 'TileSpacing', 'compact');
            nexttile;
            plot(T.Channel, T.SetV, 'o', T.Channel, T.ReadbackV, 'x', 'MarkerSize', 8, 'LineWidth', 1.2);
            hold on;
            if any(~isnan(T.MonitorV)), plot(T.Channel, T.MonitorV, 's', 'MarkerSize', 8); end
            grid on; ylabel('Voltage (V)');
            legend({'set (cache)', 'readback (SOUR:VOLT?)', 'monitor port'}, 'Location', 'best');
            nexttile;
            if any(~isnan(T.MonitorV))
                bar(T.Channel, 1e6 * T.MonitorMinusReadbackV);
                ylabel('V_{monitor} - V_{readback} (\muV)');
            else
                bar(T.Channel, 1e6 * (T.ReadbackV - T.SetV));
                ylabel('V_{readback} - V_{set} (\muV)');
            end
            grid on; xlabel('Channel');
        end

        function fig = plotDiagnostics(D)
            % PLOTDIAGNOSTICS  Voltages, |currents| and board temperatures.
            fig = figure('Name', 'QDAC diagnostics', 'Color', 'w');
            tiledlayout(1, 3, 'TileSpacing', 'compact');
            nexttile; bar(D.channels.Channel, D.channels.Voltage_V);
            grid on; xlabel('Channel'); ylabel('V_{DC} (V)'); title('DC output');
            nexttile; semilogy(D.channels.Channel, abs(D.channels.Current_A), 'o-');
            grid on; xlabel('Channel'); ylabel('|I| (A)'); title('Current sensor');
            nexttile; imagesc(D.temperatureC); colorbar; axis image;
            set(gca, 'XTick', 1:3, 'XTickLabel', {'L','M','R'}, 'YTick', 1:3, ...
                'YTickLabel', {'ch 1-8','ch 9-16','ch 17-24'});
            title('Board temperature (\circC)');
        end

        function fig = plotTraces(traces, names, opts)
            % PLOTTRACES  Preview normalised AWG traces (1 us per sample).
            %   traces: cell array of vectors; names: cellstr.
            %   'Scale' [V] per trace (default 1) to show output volts;
            %   'Zoom'  [t0 t1] in seconds for a second, zoomed panel.
            arguments
                traces cell
                names  cell
                opts.Scale double = 1
                opts.Zoom  double = []
            end
            scale = QDAC.expand(opts.Scale, numel(traces));
            fig = figure('Name', 'QDAC AWG traces', 'Color', 'w');
            nTiles = 1 + ~isempty(opts.Zoom);
            tiledlayout(nTiles, 1, 'TileSpacing', 'compact');
            for tile = 1:nTiles
                nexttile; hold on;
                for k = 1:numel(traces)
                    t = (0:numel(traces{k}) - 1) * QDAC.SAMPLE_PERIOD;
                    plot(t * 1e3, scale(k) * traces{k}, 'LineWidth', 1.1);
                end
                grid on; xlabel('Time (ms)');
                if all(scale == 1), ylabel('Normalised amplitude'); else, ylabel('AWG output (V)'); end
                if tile == 2
                    xlim(opts.Zoom * 1e3); title('Zoom');
                else
                    title('AWG traces (1 MS/s)');
                    legend(names, 'Interpreter', 'none', 'Location', 'eastoutside');
                end
            end
        end
    end
end