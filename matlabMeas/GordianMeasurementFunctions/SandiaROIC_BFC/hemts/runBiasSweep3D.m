function results = runBiasSweep3D(cfgUser)
% RUNBIASSWEEP3D  Grid search over (Vg, Vd1, Vd2) for the -3 dB bandwidth of a
% two-stage cascode / source-follower amplifier biased by three SIM928 sources
% (SIM900 mainframe) and characterised with the MFLI Sweeper (MFLIFreqSweep).
%
%   results = runBiasSweep3D()        % defaults from localDefaults() below
%   results = runBiasSweep3D(cfg)     % any field of cfg overrides the default
%
%   Example (coarse pass, then refine around the optimum):
%     r1 = runBiasSweep3D(struct('Vg_V', linspace(-0.4,0,5)));
%     plotBiasSweep3D(r1);
%
% BIAS SEQUENCING (assumes DEPLETION-mode FETs, e.g. HEMT/JFET -- CHANGE if not):
%   power-up  : gate ramped to its first setpoint BEFORE drains are raised
%   power-down: drains ramped to 0 V BEFORE the gate is returned to 0 V
%   onCleanup guarantees power-down on normal exit, error, or Ctrl-C.
%
% Result array index convention: (iVg, iVd1, iVd2, iFreq).
%
% Dependencies on path: SIM900.m (patched), MFLIFreqSweep.m (patched with
% 'xmapping' and 'plotdata' parameters), extractBandwidth3dB.m, ziDAQ.

if nargin < 1, cfgUser = struct(); end
cfg = mergeStruct(localDefaults(), cfgUser);

% ---------------- Pre-flight checks (no hardware touched yet) ----------------
assertInLimits(cfg.Vg_V,  cfg.lim.Vg,  'Vg');
assertInLimits(cfg.Vd1_V, cfg.lim.Vd1, 'Vd1');
assertInLimits(cfg.Vd2_V, cfg.lim.Vd2, 'Vd2');

nG  = numel(cfg.Vg_V);  nD1 = numel(cfg.Vd1_V);  nD2 = numel(cfg.Vd2_V);
nPts      = nG * nD1 * nD2;
nF        = getArg(cfg.sweepArgs, 'samplecount', 200);
drive_Vpk = getArg(cfg.sweepArgs, 'amplitude', 1e-3);   % MFLI sigout amplitude [Vpk]

% Rough duration estimate: per frequency point the Sweeper waits for the
% n-th order filter step response to settle to within epsilon, then averages.
tc    = getArg(cfg.sweepArgs, 'tc', 0.01);
order = getArg(cfg.sweepArgs, 'order', 1);
eps_s = getArg(cfg.sweepArgs, 'sweep_inaccuracy', 1e-4);
tSettle = tc * gammaincinv(1 - eps_s, order);  % solves P(n, t/tc) = 1 - eps
tAvg    = 5 * tc;                              % averaging/tc = 5 in MFLIFreqSweep
tSweep  = nF * (tSettle + tAvg) + 3;           % + ~3 s API session overhead
tTotal  = nPts * (tSweep + cfg.biasSettle_s);
fprintf('Grid: %d x %d x %d = %d bias points, %d freqs each.\n', nG, nD1, nD2, nPts, nF);
fprintf('Estimated duration (fixed tc, excl. ramps): %.1f min\n', tTotal/60);

% ---------------- Preallocate outputs ----------------
sz = [nG, nD1, nD2];
results.cfg        = cfg;
results.Vg_V       = cfg.Vg_V;   results.Vd1_V = cfg.Vd1_V;   results.Vd2_V = cfg.Vd2_V;
results.f_Hz       = nan(1, nF);
results.Gmag       = nan([sz, nF]);   % |V_out / V_in| [V/V]
results.phase_rad  = nan([sz, nF]);
results.f3dB_Hz    = nan(sz);
results.G0         = nan(sz);         % passband gain [V/V]
results.peaking_dB = nan(sz);
results.censored   = false(sz);
results.done       = false(sz);

% ---------------- Hardware bring-up ----------------
sim = SIM900(cfg.comPort);
fprintf('SIM900: %s\n', strtrim(sim.identifier));
cleanupObj = onCleanup(@() safeShutdown(sim, cfg)); %#ok<NASGU>

% Bring drain setpoints to 0 V first (handles stale setpoints from a previous
% session, whether or not those outputs are currently ON), then gate, then drains.
rampTo(sim, cfg.slot.Vd2, 0, [0 0], cfg);
rampTo(sim, cfg.slot.Vd1, 0, [0 0], cfg);
sim.setOutputSIM900Port(cfg.slot.Vg, 'ON');
rampTo(sim, cfg.slot.Vg, cfg.Vg_V(1), cfg.lim.Vg, cfg);
sim.setOutputSIM900Port(cfg.slot.Vd1, 'ON');
sim.setOutputSIM900Port(cfg.slot.Vd2, 'ON');

% ---------------- Serpentine grid traversal ----------------
% Reversing the inner loops on alternate passes keeps every bias change at
% one grid step: no large jumps (device stress) and shorter ramps (time).
t0 = tic;  nDone = 0;  rowCount = 0;
for iG = 1:nG
    rampTo(sim, cfg.slot.Vg, cfg.Vg_V(iG), cfg.lim.Vg, cfg);
    for iD1 = serp(nD1, iG)
        rampTo(sim, cfg.slot.Vd1, cfg.Vd1_V(iD1), cfg.lim.Vd1, cfg);
        rowCount = rowCount + 1;
        for iD2 = serp(nD2, rowCount)
            rampTo(sim, cfg.slot.Vd2, cfg.Vd2_V(iD2), cfg.lim.Vd2, cfg);
            pause(cfg.biasSettle_s);                  % thermal / trap settling

            data = MFLIFreqSweep(cfg.mfliID, cfg.sweepArgs{:});
            [f, R_rms, phi] = unpackSweep(data, cfg.mfliID);

            if ~isempty(f)
                n    = min(numel(f), nF);
                Gvv  = sqrt(2) * R_rms(1:n) / drive_Vpk;   % Vrms -> Vpk, / input Vpk
                results.Gmag(iG, iD1, iD2, 1:n)      = Gvv;
                results.phase_rad(iG, iD1, iD2, 1:n) = phi(1:n);
                if all(isnan(results.f_Hz)), results.f_Hz(1:n) = f(1:n); end

                [bw, G0, inf3] = extractBandwidth3dB(f(1:n), Gvv, cfg.bwArgs{:});
                results.f3dB_Hz(iG, iD1, iD2)    = bw;
                results.G0(iG, iD1, iD2)         = G0;
                results.peaking_dB(iG, iD1, iD2) = inf3.peaking_dB;
                results.censored(iG, iD1, iD2)   = inf3.censored;
            else
                warning('Empty sweep at Vg=%.3f, Vd1=%.3f, Vd2=%.3f V.', ...
                        cfg.Vg_V(iG), cfg.Vd1_V(iD1), cfg.Vd2_V(iD2));
            end
            results.done(iG, iD1, iD2) = true;

            nDone = nDone + 1;
            tEl   = toc(t0);
            fprintf(['[%4d/%4d] Vg=%+.3f Vd1=%+.3f Vd2=%+.3f V | G0=%7.3f V/V | ' ...
                     'f3dB=%9.3f kHz%s | ETA %.1f min\n'], nDone, nPts, ...
                     cfg.Vg_V(iG), cfg.Vd1_V(iD1), cfg.Vd2_V(iD2), ...
                     results.G0(iG,iD1,iD2), results.f3dB_Hz(iG,iD1,iD2)/1e3, ...
                     repmat(' (>stop)', 1, double(results.censored(iG,iD1,iD2))), ...
                     tEl/nDone*(nPts - nDone)/60);

            save(cfg.outFile, 'results');             % crash-safe incremental save
        end
    end
end

% ---------------- Optimum subject to gain constraint ----------------
results = selectOptimum(results, cfg);
save(cfg.outFile, 'results');
fprintf('\nSaved to %s\n', cfg.outFile);
% cleanupObj goes out of scope here -> safeShutdown ramps everything to 0 V.
end

% =============================================================================
function cfg = localDefaults()
% ---- Instrument addresses ----
cfg.comPort  = 'COM3';      % SIM900 serial port
cfg.mfliID   = 'dev2061';   % MFLI device ID (MF-5M option: sweeps to 5 MHz)
cfg.slot.Vg  = 6;           % SIM900 slot: Vg  -> IC1 (common-gate) gate via R1
cfg.slot.Vd1 = 7;           % SIM900 slot: Vd1 -> R2/C4 filter -> R3 -> IC1 drain
cfg.slot.Vd2 = 8;           % SIM900 slot: Vd2 -> IC2 (follower) drain

% ---- Bias grid [V] (coarse first pass inside the allowed ranges) ----
cfg.Vg_V  = 0.30:0.15:0.90;
cfg.Vd1_V = 1.20:0.30:2.10;
cfg.Vd2_V = 1.80:0.20:2.40;

% ---- Hard safety limits [V]: grid is rejected before any hardware access ----
cfg.lim.Vg  = [0.0, 0.9];
cfg.lim.Vd1 = [0.0, 2.1];
cfg.lim.Vd2 = [0.0, 2.4];

% ---- Ramp / settling ----
cfg.rampStep_V   = 0.010;   % ramp increment [V]
cfg.rampPause_s  = 0.020;   % dwell after each increment [s]
cfg.biasSettle_s = 2.0;     % dwell after reaching a bias point [s]

% ---- Frequency sweep, forwarded verbatim to MFLIFreqSweep ----
cfg.sweepArgs = {'startfreq', 2e4, 'stopfreq', 3e6, 'samplecount', 80, ...
                 'amplitude', 1e-3, 'tc', 0.01, 'order', 1, ...
                 'sweep_inaccuracy', 1e-4, 'xmapping', 1, 'plotdata', 0};

% ---- Bandwidth extraction / figure of merit ----
% 'peak' reference: the ~50 kHz high-pass of the injection path makes the
% low-frequency points unusable as a passband reference.
cfg.bwArgs        = {'RefMode', 'peak'};
cfg.minGain_VV    = 0;      % only bias points with G0 >= this are eligible [V/V]
cfg.maxPeaking_dB = 1.0;    % reject points whose response peaks more than this above
                            % the mid-band gain at cfg.fMid_Hz [dB]
cfg.fMid_Hz       = 2e5;    % mid-band reference frequency for the peaking test [Hz]

cfg.outFile = sprintf('biasSweep3D_%s.mat', datestr(now, 'yyyymmdd_HHMMSS'));
end

% =============================================================================
function results = selectOptimum(results, cfg)
% Maximise f3dB over points satisfying G0 >= minGain. Censored points
% (f3dB > stopfreq) are ranked at stopfreq and flagged: if the optimum is
% censored the sweep window must be widened before the result is meaningful.
score = results.f3dB_Hz;
fStop = getArg(cfg.sweepArgs, 'stopfreq', 1e5);
score(results.censored) = fStop;
score(~(results.G0 >= cfg.minGain_VV)) = NaN;
% Flatness constraint: peak gain relative to the gain at fMid (interpolated in log f)
[~, iMid] = min(abs(log10(results.f_Hz) - log10(cfg.fMid_Hz)));
Gmid = results.Gmag(:, :, :, iMid);
results.peakOverMid_dB = 20*log10(results.G0 ./ Gmid);
score(results.peakOverMid_dB > cfg.maxPeaking_dB) = NaN;

if all(isnan(score(:)))
    warning('No bias point satisfies G0 >= %g V/V and peaking <= %g dB.', ...
            cfg.minGain_VV, cfg.maxPeaking_dB);
    results.best = [];
    return
end
[~, iLin] = max(score(:));                     % max ignores NaN
[iG, iD1, iD2] = ind2sub(size(score), iLin);

results.best = struct('iG', iG, 'iD1', iD1, 'iD2', iD2, ...
    'Vg_V', cfg.Vg_V(iG), 'Vd1_V', cfg.Vd1_V(iD1), 'Vd2_V', cfg.Vd2_V(iD2), ...
    'f3dB_Hz', results.f3dB_Hz(iG, iD1, iD2), 'G0', results.G0(iG, iD1, iD2), ...
    'censored', results.censored(iG, iD1, iD2));

fprintf('\nOptimum: Vg=%+.3f V, Vd1=%+.3f V, Vd2=%+.3f V -> f3dB = %.3f kHz, G0 = %.3f V/V\n', ...
        results.best.Vg_V, results.best.Vd1_V, results.best.Vd2_V, ...
        results.best.f3dB_Hz/1e3, results.best.G0);
nCens = nnz(results.censored);
if nCens > 0
    warning('%d point(s) have f3dB > stopfreq = %.0f Hz; increase stopfreq.', nCens, fStop);
end
if results.best.iG  == 1 || results.best.iG  == numel(cfg.Vg_V)  || ...
   results.best.iD1 == 1 || results.best.iD1 == numel(cfg.Vd1_V) || ...
   results.best.iD2 == 1 || results.best.iD2 == numel(cfg.Vd2_V)
    warning('Optimum lies on the grid boundary: the true optimum may be outside the swept range.');
end
end

% =============================================================================
function rampTo(sim, slot, V, lim, cfg)
% Redundant run-time limit check immediately before every hardware write.
if V < lim(1) || V > lim(2)
    error('runBiasSweep3D:limit', 'Setpoint %.3f V on slot %d outside [%g, %g] V.', ...
          V, slot, lim(1), lim(2));
end
sim.rampSIM900Voltage(slot, V, cfg.rampPause_s, cfg.rampStep_V);
end

function safeShutdown(sim, cfg)
% Drains to 0 V first, then gate. Outputs are left ON at 0 V so that the gate
% is held at ground rather than floating; switch off manually if preferred.
fprintf('\n[shutdown] Ramping Vd2, Vd1, then Vg to 0 V ...\n');
try
    sim.rampSIM900Voltage(cfg.slot.Vd2, 0, cfg.rampPause_s, cfg.rampStep_V);
    sim.rampSIM900Voltage(cfg.slot.Vd1, 0, cfg.rampPause_s, cfg.rampStep_V);
    sim.rampSIM900Voltage(cfg.slot.Vg,  0, cfg.rampPause_s, cfg.rampStep_V);
    fprintf('[shutdown] Done.\n');
catch ME
    warning('Shutdown FAILED (%s). CHECK BIAS SUPPLIES MANUALLY.', ME.message);
end
try, fclose(sim.client); catch, end
end

function [f, R, phi] = unpackSweep(data, devID)
% Extract (grid, r, phase) of demod 0, first sweep, from the ziDAQ read() struct.
f = [];  R = [];  phi = [];
if isempty(data), return; end
dev = lower(devID);
if ~isfield(data, dev)
    fn = fieldnames(data);  dev = fn{1};
end
s   = data.(dev).demods(1).sample{1};
f   = s.grid(:).';
R   = s.r(:).';
phi = s.phase(:).';
end

function idx = serp(n, pass)
% Forward index on odd passes, reversed on even passes.
idx = 1:n;
if mod(pass, 2) == 0, idx = fliplr(idx); end
end

function v = getArg(args, name, default)
% Value following 'name' in a name-value cell array, else default.
k = find(cellfun(@(a) ischar(a) && strcmpi(a, name), args), 1, 'last');
if isempty(k), v = default; else, v = args{k + 1}; end
end

function assertInLimits(V, lim, label)
if any(V < lim(1) | V > lim(2))
    error('runBiasSweep3D:limit', '%s grid [%g, %g] V exceeds limits [%g, %g] V.', ...
          label, min(V), max(V), lim(1), lim(2));
end
end

function s = mergeStruct(s, o)
% Recursive override of default struct s by user struct o.
fn = fieldnames(o);
for k = 1:numel(fn)
    if isfield(s, fn{k}) && isstruct(s.(fn{k})) && isstruct(o.(fn{k}))
        s.(fn{k}) = mergeStruct(s.(fn{k}), o.(fn{k}));
    else
        s.(fn{k}) = o.(fn{k});
    end
end
end