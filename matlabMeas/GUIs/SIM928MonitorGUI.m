classdef SIM928MonitorGUI < handle
    %SIM928MONITORGUI  Read-only monitor window for SIM928 sources in a SIM900.
    %
    %   One row per SIM900 slot, showing
    %     gate/slot | setpoint (V) | output ON/OFF | battery A | battery B | service
    %   Battery states: ON = driving the output, CHARGE = charging,
    %   READY = charged, on standby.
    %
    %   Nothing can be changed from this window. Unlike the QDAC/baselDAC
    %   classes, the SIM900 driver keeps no cached state, so EVERY update
    %   (Update All, auto-refresh, g.update) queries the instrument:
    %   VOLT?, EXON? and BATS? in one CONN ... XYZ cycle per slot.
    %
    %   The voltage is the programmed setpoint (VOLT?). The SIM928 has no
    %   output read-back, so this is not a measurement.
    %
    %   USAGE
    %     sim = SIM900('COM3');
    %     g = SIM928MonitorGUI('sim', 'Slots', [1 2 5]);             % variable name in base
    %     g = SIM928MonitorGUI(sim, 'Slots', 1:4, 'Names', {'TG','LB','RB','P1'});
    %     g = SIM928MonitorGUI('sim', 'Slots', 1:3, 'Pinout', 'pinout_sandia_roic.m', ...
    %                          'AutoRefresh', true, 'Period', 10);
    %     g.update();           % from a script, after setting voltages
    %     g.updateSlots([2 5]); % only some slots
    %
    %   Name-value options
    %     'Slots'        SIM900 slots that hold a SIM928 (default 1:8). List only
    %                    populated slots: an empty slot costs one 'Timeout' per query.
    %     'Names'        labels per slot, same length as 'Slots' (optional)
    %     'Pinout'       pinout struct, name of a base-workspace struct, or a pinout
    %                    script AS TEXT (see DACMonitorGUI). pinout.<gate>.device must
    %                    be the SIM900 object (matched by COM port) or its variable
    %                    name as text, pinout.<gate>.port the slot.
    %     'AutoRefresh'  re-read periodically (default false)
    %     'Period'       auto-refresh period [s] (default 10)
    %     'Timeout'      serial timeout used while the GUI reads [s] (default 1)
    %     'ReadOnOpen'   read once on opening (default true)
    %
    %   SAFETY WITH RUNNING SCRIPTS
    %     MATLAB runs timer and button callbacks while a script is in pause(),
    %     e.g. between the steps of rampSIM900Voltage, when the mainframe is
    %     still connected to that slot. The driver records the connected slot
    %     in SIM900.portLock(comPort); the GUI does not read while it is set.
    %     Auto-refresh then skips that tick. A button press tells you which
    %     slot is busy and offers 'Read anyway': that sends the escape string
    %     first, which is only right if a script died while connected (stale
    %     lock). Doing so during a live ramp would break the ramp.

    % =====================================================================
    properties (SetAccess = private)
        UIFigure
        instrumentName                  % variable name in the base workspace
        slots                           % 1 x N SIM900 slot numbers
        gateNames                       % 1 x N cellstr, '' = no name
        pinoutSource = ''
        lastState                       % 1 x N cell: last querySIM900State result
    end

    properties (Access = private)
        statusLabel
        pinoutVarField
        showNamesBox
        autoBox
        periodField
        nameLabels                      % 1 x N uilabel
        voltLabels                      % 1 x N uilabel
        outLabels                       % 1 x N uilabel
        battLabels                      % N x 2 uilabel (A, B)
        servLabels                      % 1 x N uilabel
        refreshTimer
        reading = false                 % re-entrancy guard
        timeout = 1
    end

    properties (Constant, Access = private)
        VOLT_FORMAT = '%+.3f'           % 1 mV = SIM928 resolution
        C_PLAIN = [0.96 0.96 0.96]
        C_GREEN = [0.75 0.93 0.75]      % output ON, battery ON
        C_AMBER = [1.00 0.84 0.50]      % output OFF, battery CHARGE, service lit
        C_BLUE  = [0.72 0.85 1.00]      % battery READY
        C_RED   = [1.00 0.70 0.70]      % no reply / unknown
        C_DUPL  = [1.00 0.90 0.60]      % two gates on one slot
        % Warning printed by legacy serial 'query' on a timeout
        TIMEOUT_WARN = 'MATLAB:serial:fgetl:unsuccessfulRead'
    end

    % =====================================================================
    %  CONSTRUCTION / DESTRUCTION
    % =====================================================================
    methods
        function app = SIM928MonitorGUI(instrumentName, opts)
            arguments
                instrumentName = 'sim'
                opts.Slots (1,:) double {mustBeInteger, mustBePositive} = 1:8
                opts.Names = {}
                opts.Pinout = []
                opts.AutoRefresh (1,1) logical = false
                opts.Period (1,1) double {mustBePositive} = 10
                opts.Timeout (1,1) double {mustBePositive} = 1
                opts.ReadOnOpen (1,1) logical = true
            end
            if isobject(instrumentName)
                nm = SIM928MonitorGUI.findBaseVariable(instrumentName);
                if isempty(nm)
                    error('SIM928MonitorGUI:notInBase', ...
                        ['This SIM900 object is not stored in a base-workspace variable. ' ...
                         'Create it at the command line, then pass its name, e.g. ' ...
                         'SIM928MonitorGUI(''sim'').']);
                end
                instrumentName = nm;
            end
            if any(opts.Slots > 8) || numel(unique(opts.Slots)) ~= numel(opts.Slots)
                error('SIM928MonitorGUI:slots', 'Slots must be distinct SIM900 slots 1-8.');
            end
            app.instrumentName = char(instrumentName);
            sim = app.getSIM();
            app.slots     = opts.Slots;
            app.timeout   = opts.Timeout;
            n             = numel(app.slots);
            app.gateNames = repmat({''}, 1, n);
            app.lastState = cell(1, n);

            if ~isempty(opts.Names)
                nm = cellstr(opts.Names);
                if numel(nm) ~= n
                    error('SIM928MonitorGUI:names', ...
                        '''Names'' needs %d entries, one per slot in ''Slots''.', n);
                end
                app.gateNames = nm(:).';
            end

            app.createComponents(sim);
            if ~isempty(opts.Names)
                app.showNamesBox.Value = true;
                app.refreshNames();
            end
            if ~isempty(opts.Pinout)
                app.loadPinout(opts.Pinout);
            end

            if opts.ReadOnOpen
                app.onRead(1:n);
            else
                app.setStatus('Not read yet: press Update All.');
            end

            if opts.AutoRefresh
                app.periodField.Value = opts.Period;
                app.autoBox.Value = true;
                app.setAutoRefresh(true);
            else
                app.periodField.Value = opts.Period;
            end
        end

        function delete(app)
            app.stopTimer();
            if ~isempty(app.UIFigure) && isvalid(app.UIFigure)
                delete(app.UIFigure);
            end
        end
    end

    % =====================================================================
    %  PUBLIC API
    % =====================================================================
    methods
        function update(app)
            % UPDATE  Read all slots (skipped if a script holds the SIM900).
            app.readInstrument(1:numel(app.slots), false);
        end

        function updateSlots(app, slotList)
            % UPDATESLOTS  Read the given SIM900 slot numbers only.
            [tf, rows] = ismember(slotList, app.slots);
            app.readInstrument(rows(tf), false);
        end

        function ok = readInstrument(app, rows, force)
            % READINSTRUMENT  Query the given rows and show the result.
            %   force = true: if a slot is marked busy, send the escape
            %   string first (clears a stale lock). Returns false if skipped.
            if nargin < 2 || isempty(rows), rows = 1:numel(app.slots); end
            if nargin < 3, force = false; end
            ok = false;
            if app.reading, return; end                 % already inside a read
            sim  = app.getSIM();
            busy = app.busyPort(sim);
            if busy ~= 0
                if ~force
                    app.setStatus(sprintf(['Skipped at %s: the SIM900 is connected to slot %d ' ...
                        '(a script is using it).'], app.stamp(), busy));
                    return
                end
                disconnectSIM900Port(sim);              % escape -> mainframe, clears the lock
            end

            app.reading = true;
            cl      = sim.client;
            oldTo   = cl.Timeout;
            oldWarn = warning('off', SIM928MonitorGUI.TIMEOUT_WARN);
            restore = onCleanup(@() app.endRead(cl, oldTo, oldWarn));
            cl.Timeout = app.timeout;
            try
                flushinput(cl);                         % drop stale replies
            catch
            end

            failed = [];
            for r = rows(:).'
                try
                    st = sim.querySIM900State(app.slots(r));
                    st.error = '';
                    if isnan(st.voltage) && isnan(st.output) && all(isnan(st.battery))
                        st.error = sprintf('No reply from slot %d (empty slot or timeout).', app.slots(r));
                    end
                catch ME
                    st = struct('port', app.slots(r), 'voltage', NaN, 'output', NaN, ...
                        'battery', [NaN NaN], 'A', "?", 'B', "?", 'service', NaN, ...
                        'error', ME.message);
                end
                st.time = datetime('now');
                if ~isempty(st.error), failed(end+1) = app.slots(r); end %#ok<AGROW>
                app.showRow(r, st);
            end
            clear restore

            msg = sprintf('Read %d slot(s) at %s%s', numel(rows), app.stamp(), app.pinoutSuffix());
            if ~isempty(failed)
                msg = sprintf('%s  |  NO REPLY from slot(s) %s', msg, mat2str(failed));
            end
            app.setStatus(msg);
            ok = true;
        end

        function loadPinout(app, src)
            % LOADPINOUT  Use gate names from a pinout (struct | base variable | script).
            varName = strtrim(app.pinoutVarField.Value);
            if isempty(varName), varName = 'pinout'; end
            if isstruct(src)
                p = src;
                label = 'struct';
            else
                s = strtrim(char(src));
                isVar = isvarname(s) && evalin('base', sprintf('exist(''%s'', ''var'')', s));
                if ~isVar && ~endsWith(s, '.m', 'IgnoreCase', true) && exist(s, 'file') == 2
                    s = which(s);
                end
                if endsWith(s, '.m', 'IgnoreCase', true)
                    if ~isfile(s)
                        error('SIM928MonitorGUI:noFile', 'Pinout script "%s" not found.', s);
                    end
                    evalin('base', sprintf('run(''%s'');', strrep(s, '''', '''''')));
                    [~, f, e] = fileparts(s);
                    label = [f e];
                else
                    varName = s;
                    label = s;
                end
                if ~evalin('base', sprintf('exist(''%s'', ''var'')', varName))
                    error('SIM928MonitorGUI:noPinout', ...
                        'No variable "%s" in the base workspace after loading the pinout.', varName);
                end
                p = evalin('base', varName);
            end

            [names, msgs] = SIM928MonitorGUI.mapPinout(p, app.getSIM(), app.instrumentName, 8);
            app.gateNames = names(app.slots);
            app.pinoutSource = label;
            app.showNamesBox.Value = true;
            app.refreshNames();

            nMapped = sum(~cellfun(@isempty, app.gateNames));
            txt = sprintf('Pinout %s: %d of %d slots named.', label, nMapped, numel(app.slots));
            if nMapped == 0
                txt = [txt ' No entries for this SIM900 - was the pinout built for another object?'];
            end
            app.setStatus(txt);
            if ~isempty(msgs)
                uialert(app.UIFigure, strjoin(msgs, newline), 'Pinout notes', 'Icon', 'warning');
            end
        end
    end

    % =====================================================================
    %  DISPLAY
    % =====================================================================
    methods (Access = private)
        function showRow(app, r, st)
            app.lastState{r} = st;
            C = struct('plain', SIM928MonitorGUI.C_PLAIN, 'green', SIM928MonitorGUI.C_GREEN, ...
                'amber', SIM928MonitorGUI.C_AMBER, 'blue', SIM928MonitorGUI.C_BLUE, ...
                'red', SIM928MonitorGUI.C_RED);

            if ~isempty(st.error)
                paint(app.voltLabels(r), 'no reply', C.red, st.error);
                paint(app.outLabels(r),  '?', C.red, st.error);
                paint(app.battLabels(r, 1), '?', C.red, st.error);
                paint(app.battLabels(r, 2), '?', C.red, st.error);
                paint(app.servLabels(r), '?', C.red, st.error);
                return
            end

            % setpoint
            if isnan(st.voltage)
                paint(app.voltLabels(r), '?', C.red, 'No valid VOLT? reply');
            else
                paint(app.voltLabels(r), sprintf(SIM928MonitorGUI.VOLT_FORMAT, st.voltage), ...
                    [1 1 1], 'Programmed setpoint (VOLT?), not a measurement');
            end

            % output
            switch st.output
                case 1, paint(app.outLabels(r), 'ON',  C.green, 'Output on');
                case 0, paint(app.outLabels(r), 'OFF', C.amber,  'Output off: setpoint not applied');
                otherwise, paint(app.outLabels(r), '?', C.red, 'No valid EXON? reply');
            end

            % batteries
            ab = 'AB';
            for k = 1:2
                switch st.battery(k)
                    case 1, paint(app.battLabels(r, k), 'ON', C.green, ...
                            sprintf('Battery %s drives the output', ab(k)));
                    case 2, paint(app.battLabels(r, k), 'CHARGE', C.amber, ...
                            sprintf('Battery %s is charging', ab(k)));
                    case 3, paint(app.battLabels(r, k), 'READY', C.blue, ...
                            sprintf('Battery %s charged, on standby', ab(k)));
                    otherwise, paint(app.battLabels(r, k), '?', C.red, 'No valid BATS? reply');
                end
            end

            % service indicator
            if st.service == 1
                paint(app.servLabels(r), 'SERVICE', C.amber, ...
                    ['''Service batteries'' indicator lit: pack EEPROM cycle count at its ' ...
                     'design life. Check with querySIM900BatteryID.']);
            elseif st.service == 0
                paint(app.servLabels(r), 'OK', C.plain, 'Service batteries indicator off');
            else
                paint(app.servLabels(r), '?', C.red, 'No valid BATS? reply');
            end
        end

        function refreshNames(app)
            for r = 1:numel(app.slots)
                app.nameLabels(r).Text = app.channelText(r);
                nm = app.gateNames{r};
                if isempty(nm)
                    app.nameLabels(r).Tooltip = sprintf('SIM900 slot %d', app.slots(r));
                else
                    app.nameLabels(r).Tooltip = sprintf('SIM900 slot %d: %s', app.slots(r), nm);
                end
                if app.showNamesBox.Value && contains(nm, '/')
                    app.nameLabels(r).BackgroundColor = SIM928MonitorGUI.C_DUPL;
                else
                    app.nameLabels(r).BackgroundColor = SIM928MonitorGUI.C_PLAIN;
                end
            end
        end

        function txt = channelText(app, r)
            nm = app.gateNames{r};
            if app.showNamesBox.Value && ~isempty(nm)
                txt = sprintf('%s (%d)', nm, app.slots(r));
            else
                txt = sprintf('slot %d', app.slots(r));
            end
        end

        function setStatus(app, txt)
            if ~isempty(app.statusLabel) && isvalid(app.statusLabel)
                app.statusLabel.Text = txt;
            end
        end

        function s = pinoutSuffix(app)
            if isempty(app.pinoutSource), s = ''; else, s = ['  |  pinout: ' app.pinoutSource]; end
        end

        function sim = getSIM(app)
            name = app.instrumentName;
            if ~evalin('base', sprintf('exist(''%s'', ''var'')', name))
                error('SIM928MonitorGUI:noSIM', ...
                    'No variable "%s" in the base workspace. Connect the SIM900 first.', name);
            end
            sim = evalin('base', name);
            if ~isa(sim, 'SIM900')
                error('SIM928MonitorGUI:notSIM', '"%s" is not a SIM900 object.', name);
            end
        end

        function p = busyPort(~, sim)
            % Slot the mainframe is connected to (0 = free). 0 if the driver
            % predates SIM900.portLock.
            p = 0;
            try
                p = SIM900.portLock(sim.comPort);
            catch
            end
        end

        function endRead(app, cl, oldTimeout, oldWarn)
            try
                cl.Timeout = oldTimeout;
            catch
            end
            warning(oldWarn);
            app.reading = false;
        end
    end

    % =====================================================================
    %  AUTO-REFRESH
    % =====================================================================
    methods (Access = private)
        function setAutoRefresh(app, on)
            app.stopTimer();
            if ~on, return; end
            period = max(1, app.periodField.Value);
            app.refreshTimer = timer('Name', ['SIM928Monitor_' app.instrumentName], ...
                'ExecutionMode', 'fixedSpacing', 'Period', period, 'BusyMode', 'drop', ...
                'StartDelay', period, 'TimerFcn', @(~, ~) app.timerTick());
            start(app.refreshTimer);
        end

        function timerTick(app)
            if isempty(app.UIFigure) || ~isvalid(app.UIFigure)
                app.stopTimer();
                return
            end
            try
                app.readInstrument(1:numel(app.slots), false);   % never forces
            catch ME
                app.setStatus(['Auto-refresh stopped: ' ME.message]);
                app.autoBox.Value = false;
                app.stopTimer();
            end
        end

        function stopTimer(app)
            if ~isempty(app.refreshTimer) && isvalid(app.refreshTimer)
                stop(app.refreshTimer);
                delete(app.refreshTimer);
            end
            app.refreshTimer = [];
        end
    end

    % =====================================================================
    %  CALLBACKS
    % =====================================================================
    methods (Access = private)
        function onRead(app, rows)
            try
                sim   = app.getSIM();
                busy  = app.busyPort(sim);
                force = false;
                if busy ~= 0
                    q = sprintf(['The SIM900 is marked as connected to slot %d.\n\n' ...
                        'Either a script is using it right now (e.g. a ramp in pause()), or a ' ...
                        'script stopped with an error while connected.\n\n' ...
                        '''Read anyway'' first sends the escape string to return the mainframe ' ...
                        'to its own command set. Do this only if no script is running: ' ...
                        'it would break a running ramp.'], busy);
                    sel = uiconfirm(app.UIFigure, q, 'SIM900 busy', ...
                        'Options', {'Read anyway', 'Cancel'}, 'DefaultOption', 2, ...
                        'CancelOption', 2, 'Icon', 'warning');
                    if ~strcmp(sel, 'Read anyway'), return; end
                    force = true;
                end
                app.readInstrument(rows, force);
            catch ME
                app.setStatus(['Read failed: ' ME.message]);
                uialert(app.UIFigure, ME.message, 'Read failed');
            end
        end

        function onLoadPinout(app)
            [f, p] = uigetfile({'*.m', 'Pinout script (*.m)'}, 'Choose a pinout script');
            figure(app.UIFigure);
            if isequal(f, 0), return; end
            try
                app.loadPinout(fullfile(p, f));
            catch ME
                uialert(app.UIFigure, ME.message, 'Pinout not loaded');
            end
        end

        function onPinoutVar(app)
            name = strtrim(app.pinoutVarField.Value);
            if isempty(name), return; end
            try
                app.loadPinout(name);
            catch ME
                uialert(app.UIFigure, ME.message, 'Pinout not loaded');
            end
        end

        function onClose(app)
            sel = uiconfirm(app.UIFigure, sprintf('Close the %s monitor?', app.instrumentName), ...
                'Close', 'Options', {'Yes', 'No'}, 'DefaultOption', 1, 'CancelOption', 2);
            if strcmp(sel, 'Yes')
                delete(app);
            end
        end
    end

    % =====================================================================
    %  LAYOUT
    % =====================================================================
    methods (Access = private)
        function createComponents(app, sim)
            n = numel(app.slots);
            rowH = 26;
            app.UIFigure = uifigure('Visible', 'off', ...
                'Name', sprintf('%s monitor (SIM900 / SIM928)', app.instrumentName), ...
                'Position', [100 100 860 190 + (rowH + 6) * n]);
            app.UIFigure.CloseRequestFcn = @(~, ~) app.onClose();

            main = uigridlayout(app.UIFigure, [5 1]);
            main.RowHeight = {34, 28, '1x', 22, 22};
            main.RowSpacing = 6;

            % --- title ----------------------------------------------------
            top = uigridlayout(main, [1 2]);
            top.ColumnWidth = {'1x', '1x'};
            top.Padding = [0 0 0 0];
            uilabel(top, 'Text', sprintf('SIM928  -  %s', app.instrumentName), ...
                'FontSize', 22, 'FontWeight', 'bold', 'Interpreter', 'none');
            idn = '';
            if isprop(sim, 'identifier'), idn = strtrim(char(sim.identifier)); end
            uilabel(top, 'Text', strtrim(sprintf('%s   %s', SIM928MonitorGUI.endpoint(sim), idn)), ...
                'HorizontalAlignment', 'right', 'FontColor', [0.4 0.4 0.4], 'Interpreter', 'none');

            % --- controls -------------------------------------------------
            ctl = uigridlayout(main, [1 9]);
            ctl.ColumnWidth = {95, 105, 70, 80, 120, 85, 50, 15, '1x'};
            ctl.Padding = [0 0 0 0];
            uibutton(ctl, 'Text', 'Update All', 'FontWeight', 'bold', ...
                'Tooltip', 'Query every slot (VOLT?, EXON?, BATS?)', ...
                'Interruptible', 'off', 'BusyAction', 'cancel', ...
                'ButtonPushedFcn', @(~, ~) app.onRead(1:n));
            uibutton(ctl, 'Text', 'Load pinout...', ...
                'Tooltip', 'Run a pinout.m script in the base workspace and use its gate names', ...
                'ButtonPushedFcn', @(~, ~) app.onLoadPinout());
            uilabel(ctl, 'Text', 'Pinout var', 'HorizontalAlignment', 'right');
            app.pinoutVarField = uieditfield(ctl, 'text', 'Value', 'pinout', ...
                'Tooltip', 'Name of the pinout struct in the base workspace (Enter to load)', ...
                'ValueChangedFcn', @(~, ~) app.onPinoutVar());
            app.showNamesBox = uicheckbox(ctl, 'Text', 'Show gate names', 'Value', false, ...
                'ValueChangedFcn', @(~, ~) app.refreshNames());
            app.autoBox = uicheckbox(ctl, 'Text', 'Auto every', 'Value', false, ...
                'Tooltip', ['Periodically query the instrument. A tick is skipped while a ' ...
                            'script is connected to a slot.'], ...
                'ValueChangedFcn', @(src, ~) app.setAutoRefresh(src.Value));
            app.periodField = uieditfield(ctl, 'numeric', 'Value', 10, 'Limits', [1 3600], ...
                'ValueDisplayFormat', '%g', ...
                'ValueChangedFcn', @(~, ~) app.setAutoRefresh(app.autoBox.Value));
            uilabel(ctl, 'Text', 's');

            % --- slot table -----------------------------------------------
            g = uigridlayout(main, [n + 1, 6]);
            g.RowHeight   = [{16}, repmat({rowH}, 1, n)];
            g.ColumnWidth = {'1x', 110, 75, 85, 85, 85};
            g.Padding     = [0 0 0 0];
            g.RowSpacing  = 6;
            g.ColumnSpacing = 4;
            heads = {'Gate (slot)', 'Setpoint (V)', 'Output', 'Battery A', 'Battery B', ...
                     'Service'};
            for h = 1:numel(heads)
                lh = uilabel(g, 'Text', heads{h}, 'FontSize', 10, ...
                    'FontColor', [0.35 0.35 0.35], 'HorizontalAlignment', 'center');
                lh.Layout.Row = 1; lh.Layout.Column = h;
            end

            app.nameLabels = gobjects(1, n);
            app.voltLabels = gobjects(1, n);
            app.outLabels  = gobjects(1, n);
            app.battLabels = gobjects(n, 2);
            app.servLabels = gobjects(1, n);
            for r = 1:n
                app.nameLabels(r) = uilabel(g, 'Text', sprintf('slot %d', app.slots(r)), ...
                    'FontWeight', 'bold', 'HorizontalAlignment', 'center', ...
                    'BackgroundColor', SIM928MonitorGUI.C_PLAIN, 'Interpreter', 'none');
                app.voltLabels(r) = uilabel(g, 'Text', '', 'HorizontalAlignment', 'right', ...
                    'BackgroundColor', [1 1 1], 'FontName', 'Courier New', 'FontWeight', 'bold');
                app.outLabels(r)  = SIM928MonitorGUI.cellLabel(g);
                app.battLabels(r, 1) = SIM928MonitorGUI.cellLabel(g);
                app.battLabels(r, 2) = SIM928MonitorGUI.cellLabel(g);
                app.servLabels(r) = SIM928MonitorGUI.cellLabel(g);
                objs = {app.nameLabels(r), app.voltLabels(r), app.outLabels(r), ...
                        app.battLabels(r, 1), app.battLabels(r, 2), app.servLabels(r)};
                for c = 1:numel(objs)
                    objs{c}.Layout.Row = r + 1;
                    objs{c}.Layout.Column = c;
                end
            end

            % --- legend and status ----------------------------------------
            uilabel(main, 'FontSize', 10, 'FontColor', [0.35 0.35 0.35], 'Text', ...
                ['Output: green = ON, amber = OFF.   Battery: green = ON (driving output), ' ...
                 'amber = CHARGE, blue = READY (standby).   Service: amber = indicator lit.   ' ...
                 'Setpoint = VOLT?, not measured.']);
            app.statusLabel = uilabel(main, 'Text', '', 'FontSize', 10, 'Interpreter', 'none');

            app.UIFigure.Visible = 'on';
        end
    end

    % =====================================================================
    %  STATIC HELPERS
    % =====================================================================
    methods (Static, Access = private)
        function l = cellLabel(parent)
            l = uilabel(parent, 'Text', '', 'HorizontalAlignment', 'center', ...
                'FontWeight', 'bold', 'BackgroundColor', SIM928MonitorGUI.C_PLAIN);
        end

        function s = stamp()
            s = char(datetime('now', 'Format', 'dd-MMM-yyyy HH:mm:ss'));
        end
    end

    methods (Static)
        function [names, msgs] = mapPinout(pinout, sim, simName, n)
            % MAPPINOUT  Gate name per SIM900 slot 1..n from a pinout struct.
            names = repmat({''}, 1, n);
            msgs  = {};
            if ~isstruct(pinout)
                error('SIM928MonitorGUI:badPinout', 'The pinout must be a struct.');
            end
            gates = fieldnames(pinout);
            for k = 1:numel(gates)
                e = pinout.(gates{k});
                if ~isstruct(e) || ~isfield(e, 'device') || ~isfield(e, 'port')
                    continue
                end
                if ~SIM928MonitorGUI.sameDevice(e.device, sim, simName)
                    continue
                end
                p = e.port;
                if ~isnumeric(p) || ~isscalar(p) || mod(p, 1) ~= 0 || p < 1 || p > n
                    msgs{end+1} = sprintf('"%s": port %s is not a slot 1-%d; ignored.', ...
                        gates{k}, mat2str(p), n); %#ok<AGROW>
                    continue
                end
                if isempty(names{p})
                    names{p} = gates{k};
                else
                    names{p} = [names{p} '/' gates{k}];
                    msgs{end+1} = sprintf('Slot %d is assigned to several gates: %s.', ...
                        p, names{p}); %#ok<AGROW>
                end
            end
        end

        function tf = sameDevice(d, sim, simName)
            % Gate's device is this SIM900: its variable name as text, or a
            % SIM900 object on the same COM port (SIM900 is a value class,
            % so object identity cannot be used).
            if ischar(d) || isstring(d)
                tf = strcmp(char(d), simName);
                return
            end
            tf = isa(d, 'SIM900') && isscalar(d);
            if tf
                a = SIM928MonitorGUI.endpoint(d);
                tf = ~isempty(a) && strcmp(a, SIM928MonitorGUI.endpoint(sim));
            end
        end

        function name = findBaseVariable(obj)
            % Name of the base-workspace SIM900 variable on the same COM port.
            name = '';
            a = SIM928MonitorGUI.endpoint(obj);
            vars = evalin('base', 'whos');
            for k = 1:numel(vars)
                if ~strcmp(vars(k).class, class(obj)), continue; end
                v = evalin('base', vars(k).name);
                if isscalar(v) && ~isempty(a) && strcmp(a, SIM928MonitorGUI.endpoint(v))
                    name = vars(k).name;
                    return
                end
            end
        end

        function a = endpoint(sim)
            % COM port of a SIM900 object ('' if unknown).
            a = '';
            if isprop(sim, 'comPort')
                v = sim.comPort;
                if isstring(v), v = char(v); end
                if ischar(v), a = strtrim(v); end
            end
        end
    end
end

% -------------------------------------------------------------------------
function paint(lbl, txt, bg, tip)
    lbl.Text = txt;
    lbl.BackgroundColor = bg;
    lbl.Tooltip = tip;
end

