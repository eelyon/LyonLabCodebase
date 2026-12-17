function rampDACVolts(dac, channels, voltages, numSteps, varargin)
%RAMPDACVOLTS  Ramp DAC channels to a target, whichever DAC object you hand it.
%
%   rampDACVolts(dac, channels, voltages)
%   rampDACVolts(dac, channels, voltages, numSteps)
%   rampDACVolts(dac, channels, voltages, numSteps, dwell)       <- positional
%   rampDACVolts(..., 'Dwell', d, 'Wait', tf, 'DwellUnits', u)   <- named
%
%   channels  vector of channel numbers
%   voltages  matching vector of target voltages [V], or a scalar
%   numSteps  number of INCREMENTS (default 100). baselDAC and QDAC use the
%             same convention: dV = (target - start)/numSteps, levels
%             start + k*dV for k = 1 ... numSteps; the first increment is
%             applied at once and the last level is the target.
%                 0 -> 1 V, numSteps = 2:  0.5, 1.0 V
%             numSteps = 1 is a single jump to the target.
%   dwell     time per step, IN SECONDS by default. Optional.
%
%   The fifth argument is taken as the dwell if it is numeric, so no name
%   is needed:
%       rampDACVolts(basel, [1 2], [1 -1], 200, 1e-3);
%
%   UNITS. Dwell is in SECONDS unless you say otherwise. If your existing
%   scripts pass microseconds (as sigDACRamp does), either scale them or
%   pass the units once per call:
%       rampDACVolts(sig, 3, 0.5, 100, 200, 'DwellUnits', 'us');  % 200 us
%       rampDACVolts(sig, 3, 0.5, 100, 200e-6);                   % same
%   As a guard against silent unit errors, a dwell of 40 s or more given in
%   seconds is rejected - that is almost always a microsecond value.
%
%   The underlying drivers disagree about units; this wrapper converts:
%     baselDAC  seconds  - extra wait after each acknowledged multiple-SET
%     QDAC      seconds  - SOUR:SWE:DWEL, minimum 2e-6 s (rounded to 1 us)
%     sigDAC    MICROseconds - sigDACRamp(...,dwellUs), 40 to 16383 us
%
%   PER-DAC BEHAVIOUR
%     baselDAC  Software-stepped multiple-SET writes via baselDACRampVoltage,
%               always blocking ('Wait' is ignored). Over Ethernet the levels
%               are sent dwell apart and the DAC's replies are checked after
%               the last level, so the step period is ~dwell (the DAC takes
%               at most ~1 kHz single SETs). Over RS-232 each reply is read
%               before the dwell: period = handshake + dwell. Default dwell 5 ms.
%               The dwell is waited by delay.m, which must be on the path
%               (dwell 0 needs no delay.m).
%               Every channel must be in DAC mode: a channel driven by a
%               RAMP/STEP generator or an AWG, or in synchronous (SYN) update
%               mode, is refused with an error.
%
%     QDAC      Hardware sweep generator, staircase (STEP) mode, count 1,
%               via QDACRampVoltage (SWE:POIN = numSteps, SWE:STARt =
%               start + dV). numSteps = 1 is a plain jump (FIXed mode, honours
%               a DC slew limit). Default dwell 5 ms. 'Wait' (default true)
%               polls the instrument until the sweep has ended AND the outputs
%               read back at the target (also covers a finite slew rate).
%               Channels in FILTer = DC cannot sweep; QDACRampVoltage steps
%               those from MATLAB (>= 5 ms per step).
%               For a true analog ramp rather than a staircase, use
%               QDACSmoothRampVoltage(qdac, channels, voltages, totalTime).
%
%     sigDAC    With no dwell: sigDACRampVoltage, all channels interleaved.
%               With a dwell: sigDACRamp, which is SINGLE-CHANNEL ONLY, so
%               multiple channels are ramped SEQUENTIALLY, not together.
%               A warning is issued in that case. Dwell must be within
%               40e-6 to 16383e-6 s (the firmware's own limits).
%
%   START POINT
%     baselDAC  read from the DAC (ALL M? + ALL V?) by baselDACRampVoltage.
%               Driver versions before Dec 2026 started from the cached
%               channelVoltages instead (call baselDACGetConfig first there).
%     QDAC      queries the present voltage over SCPI (order-safe)
%     sigDAC    the Arduino interpolates from its own current value
%
%   See also SETDACVOLTS, BASELDACRAMPVOLTAGE, QDACRAMPVOLTAGE,
%            QDACSMOOTHRAMPVOLTAGE, BASELDACRAMP

    if nargin < 4 || isempty(numSteps)
        numSteps = 100;
    end
    if ~isscalar(numSteps) || mod(numSteps,1) ~= 0 || numSteps < 1
        error('rampVoltage:badNumSteps', 'numSteps must be a positive integer.');
    end

    [dwellSec, wait] = parseRampOptions(varargin);
    [channels, voltages] = normalizeDACInputs(dac, channels, voltages);

    % =================================================================
    if isa(dac, 'baselDAC')
    % =================================================================
        if isempty(dwellSec), dwellSec = 4e-3; end
        baselDACRampVoltage(dac, channels, voltages, numSteps, dwellSec);

    % =================================================================
    elseif isa(dac, 'QDAC')
    % =================================================================
        if isempty(dwellSec), dwellSec = 4e-3; end
        if dwellSec < QDAC.MIN_DWELL
            error('rampVoltage:qdacDwell', ...
                ['QDAC sweep dwell must be at least %g s. ' ...
                 'Requested %.3e s.'], QDAC.MIN_DWELL, dwellSec);
        end
        % Validates against the channel's actual range (+/-2 V or +/-10 V),
        % maps start voltages per channel regardless of channel order, and
        % blocks on the instrument's own completion status when wait is true.
        QDACRampVoltage(dac, channels, voltages, numSteps, dwellSec, 'Wait', wait);

    % =================================================================
    elseif isa(dac, 'sigDAC')
    % =================================================================
        if isempty(dwellSec)
            % Interleaved multi-channel ramp, fixed 40 us firmware timing.
            sigDACRampVoltage(dac, channels, voltages, numSteps);
        else
            dwellUs = dwellSec * 1e6;
            if dwellUs < 40
                error('rampVoltage:sigDacDwellLow', ...
                    ['sigDAC dwell must be at least 40e-6 s (40 us), the ' ...
                     'firmware minimum. Requested %.3e s.'], dwellSec);
            elseif dwellUs > 16383
                error('rampVoltage:sigDacDwellHigh', ...
                    ['sigDAC dwell must not exceed 16383e-6 s (~16.4 ms); ' ...
                     'the Arduino delay is inaccurate above that. ' ...
                     'Requested %.3e s.'], dwellSec);
            end
            if numel(channels) > 1
                warning('rampVoltage:sigDacSequential', ...
                    ['sigDACRamp is single-channel, so channels %s will be ' ...
                     'ramped SEQUENTIALLY, not together. Omit the dwell to ' ...
                     'use the interleaved sigDACRampVoltage instead.'], ...
                     mat2str(channels));
            end
            for i = 1:numel(channels)
                % sigDACRamp blocks until the Arduino answers.
                sigDACRamp(dac, channels(i), voltages(i), numSteps, dwellUs);
            end
        end

    % =================================================================
    else
    % =================================================================
        error('rampVoltage:unsupportedDAC', ...
            ['Do not know how to ramp a "%s" object.\n' ...
             'Supported: baselDAC, QDAC, sigDAC. Add a branch to ' ...
             'rampDACVolts.m to extend.'], class(dac));
    end
end

% ---------------------------------------------------------------------
function [dwellSec, wait] = parseRampOptions(args)
%PARSERAMPOPTIONS  Accept dwell positionally or by name.
%   A leading numeric argument is the dwell; everything after that is
%   name-value pairs. Done by hand rather than with an arguments block,
%   because an optional positional followed by name-value pairs is
%   ambiguous there (the block would swallow 'Wait' as the dwell).

    dwellSec   = [];
    wait       = true;
    dwellRaw   = [];
    unitFactor = 1;            % seconds
    unitsGiven = false;

    % --- leading positional dwell -----------------------------------
    if ~isempty(args) && isnumeric(args{1})
        dwellRaw = args{1};
        args(1)  = [];
    end

    % --- name-value pairs -------------------------------------------
    if mod(numel(args), 2) ~= 0
        error('rampVoltage:badPairs', ...
            ['Options must be name-value pairs. If you meant to pass a ' ...
             'dwell, it must be numeric and come straight after numSteps.']);
    end
    for k = 1:2:numel(args)
        name = args{k};
        val  = args{k+1};
        if ~(ischar(name) || isstring(name))
            error('rampVoltage:badOptionName', ...
                'Expected an option name in position %d, got a %s.', ...
                k, class(name));
        end
        switch lower(char(name))
            case 'dwell'
                if ~isempty(dwellRaw)
                    error('rampVoltage:dwellTwice', ...
                        'Dwell given both positionally and as ''Dwell''.');
                end
                dwellRaw = val;
            case 'wait'
                wait = logical(val);
            case 'dwellunits'
                unitsGiven = true;
                switch lower(char(val))
                    case {'s','sec','secs','second','seconds'}
                        unitFactor = 1;
                    case {'us','usec','microsecond','microseconds'}
                        unitFactor = 1e-6;
                    case {'ms','msec','millisecond','milliseconds'}
                        unitFactor = 1e-3;
                    otherwise
                        error('rampVoltage:badUnits', ...
                            ['DwellUnits must be ''s'', ''ms'' or ''us''. ' ...
                             'Got ''%s''.'], char(val));
                end
            otherwise
                error('rampVoltage:unknownOption', ...
                    'Unknown option "%s".', char(name));
        end
    end

    if isempty(dwellRaw)
        return
    end
    if ~isnumeric(dwellRaw) || ~isscalar(dwellRaw) || ...
            ~isfinite(dwellRaw) || dwellRaw < 0
        error('rampVoltage:badDwell', ...
            'Dwell must be a non-negative finite scalar.');
    end

    % --- units guard -------------------------------------------------
    % A "seconds" dwell of 40 or more means an hour-plus ramp at typical
    % step counts. Overwhelmingly likely to be a microsecond value.
    if ~unitsGiven && dwellRaw >= 40
        error('rampVoltage:dwellUnitsSuspect', ...
            ['Dwell is interpreted as SECONDS, and %g s per step would ' ...
             'take %.1f minutes over %s steps.\n' ...
             'If you meant microseconds, pass %g*1e-6 or add ' ...
             '''DwellUnits'',''us''.\nIf you really want %g s per step, ' ...
             'add ''DwellUnits'',''s'' to say so explicitly.'], ...
             dwellRaw, dwellRaw*100/60, '100', dwellRaw, dwellRaw);
    end

    dwellSec = dwellRaw * unitFactor;
end

% ---------------------------------------------------------------------
function [channels, voltages] = normalizeDACInputs(dac, channels, voltages)
%NORMALIZEDACINPUTS  Shared argument checking for all DAC types.

    if ~isobject(dac) || ~isscalar(dac)
        error('rampVoltage:badDAC', 'First argument must be a single DAC object.');
    end
    if ~isnumeric(channels) || isempty(channels)
        error('rampVoltage:badChannels', 'Channels must be a non-empty numeric vector.');
    end
    if any(mod(channels, 1) ~= 0) || any(channels < 1)
        error('rampVoltage:badChannels', 'Channels must be positive integers.');
    end

    channels = channels(:).';

    if isscalar(voltages)
        voltages = repmat(voltages, 1, numel(channels));
    end
    voltages = voltages(:).';

    if numel(channels) ~= numel(voltages)
        error('rampVoltage:sizeMismatch', ...
            'Number of channels (%d) and voltages (%d) must match.', ...
            numel(channels), numel(voltages));
    end
    if ~isnumeric(voltages) || any(~isfinite(voltages))
        error('rampVoltage:badVoltages', 'Voltages must be finite numbers.');
    end

    if isprop(dac, 'numChannels') && ~isempty(dac.numChannels)
        if any(channels > dac.numChannels)
            error('rampVoltage:channelRange', ...
                'This %s has %d channels; channel %d requested.', ...
                class(dac), dac.numChannels, max(channels));
        end
    end

    % Both the Basel and the QDAC top out at +/-10 V. The QDAC's +/-2 V LOW
    % range is enforced inside the QDAC class itself.
    if any(abs(voltages) > 10)
        error('rampVoltage:vRange', ...
            'Voltage %+.3f V is outside the +/-10 V output range.', ...
            voltages(find(abs(voltages) > 10, 1)));
    end
end