%% correctNoiseForGainResponse.m
% -------------------------------------------------------------------------
% Refers the measured noise spectral density to the amplifier input using
% the full frequency-dependent gain |G(f)| from an MFLI frequency sweep,
% instead of a single scalar gain.
%
% Physics
% -------
%   Noise referred to the amplifier input, amplitude spectral density (ASD):
%       S_out(f) = |G(f)| * S_in(f)                      [V/sqrt(Hz)]
%   (for the PSD this reads S_out^2 = |G|^2 S_in^2).
%   The spectral-density figure has already been divided by a scalar gain:
%       S_plot(f) = S_out(f) / G0,   G0 = |G(f_ref)| (= 23.6)
%   so the input-referred ASD is
%       S_in(f) = S_plot(f) * G0 / |G(f)| = S_plot(f) / h(f),
%       h(f)    = |G(f)| / |G(f_ref)| = A(f) / A(f_ref),
%   with A(f) the MFLI sweep output amplitude at constant drive.
%   The phase of G(f) has no effect on an ASD/PSD and is ignored.
%
% Assumptions (check that they hold for your setup)
%   1. The sweep was taken at constant drive amplitude through the same
%      signal chain, with the same bias and temperature as the noise run.
%   2. The scalar gain G0 you already divided by was measured at f_ref
%      (default: the peak of the sweep, 160 kHz for MFLIFreqSweep_1208).
%   3. The noise you see is generated at the amplifier input, so it is
%      shaped by G(f). Noise added after the amplifier (scope/digitizer
%      floor, later stages) is NOT shaped by G(f), so dividing it by h(f)
%      makes it too large wherever h < 1.
%   4. No extrapolation: bins outside the sweep range [f_sw,min, f_sw,max]
%      are set to NaN.
%
% Outputs: command-window summary, a 3-panel figure, and (optionally)
% <noiseFig>_gainCorrected.mat / .fig in the current folder.
% -------------------------------------------------------------------------
% clear; clc;

%% ===================== USER CONFIGURATION ===============================
dataDir = 'C:\Users\ee_lyonlab_j409\Documents\GitHub\LyonLabCodebase\matlabMeas\Data\12_09_26\';
cfg.noiseFig   = fullfile(dataDir, 'SpectralDensity_1423.fig');  % ASD figure, already / G0
cfg.sweepFig   = fullfile(dataDir, 'MFLIFreqSweep_1421.fig');    % MFLI amplitude/phase sweep

cfg.G0         = 19.15;   % scalar gain already divided out of the ASD [V/V]
cfg.f_ref      = [];     % [Hz] frequency at which G0 was measured.
                         %   []  -> use the peak of the sweep amplitude
cfg.V_drive_pp = [];     % [Vpp] OPTIONAL drive amplitude at the amp input.
                         %   If given, the absolute gain A(f)/V_drive is used
                         %   (h = G_abs/G0) and cfg.f_ref is ignored.

cfg.fBinMin    = 1e3;    % [Hz] lower edge of the log-spaced display bins
cfg.nBins      = 1000;    % number of log-spaced display bins
cfg.intBand    = [1e4 Inf];  % [Hz] band for integrated rms noise
                             %   (clipped to where the correction exists)
cfg.saveResults = true;
%% =========================================================================

%% 1) Load data from the .fig files
[xN, yN, ~]       = readFigTraces(cfg.noiseFig);
[xS, yS, ylabS]   = readFigTraces(cfg.sweepFig);

% Noise trace = data object with the most points
[~, iN]  = max(cellfun(@numel, yN));
f_n      = xN{iN};                   % [Hz]
S_plot   = yN{iN};                   % [nV/sqrt(Hz)], already divided by G0
keep     = f_n > 0;                  % drop the DC bin (log axes, no meaning)
f_n      = f_n(keep);
S_plot   = S_plot(keep);

% Sweep amplitude: prefer the absolute 'Amplitude [V_{pp}]' axes; fall
% back to the normalized 'V_{pp}/max(V_{pp})' axes.
isAbsAx  = contains(ylabS, "V_{pp}") & ~contains(ylabS, "max");
isNormAx = contains(ylabS, "max");
if any(isAbsAx)
    k = find(isAbsAx, 1);  sweepIsAbsolute = true;
elseif any(isNormAx)
    k = find(isNormAx, 1); sweepIsAbsolute = false;
else
    error('No amplitude axes (V_{pp}) found in %s.', cfg.sweepFig);
end
[f_sw, iu] = unique(xS{k});          % sorted, unique frequency grid [Hz]
A_sw       = yS{k}(iu);              % [Vpp] (or normalized)

%% 2) Relative gain h(f) on the sweep grid
[A_pk, iPk] = max(A_sw);
f_pk        = f_sw(iPk);

if ~isempty(cfg.V_drive_pp)
    if ~sweepIsAbsolute
        error('Absolute mode needs the absolute V_{pp} sweep trace.');
    end
    G_abs = A_sw ./ cfg.V_drive_pp;            % |G(f)| [V/V]
    h_sw  = G_abs ./ cfg.G0;                   % h = |G(f)|/G0
    f_ref = NaN;
    modeStr = sprintf('absolute (V_{drive} = %.4g mVpp)', 1e3*cfg.V_drive_pp);
else
    if isempty(cfg.f_ref), f_ref = f_pk; else, f_ref = cfg.f_ref; end
    if f_ref < f_sw(1) || f_ref > f_sw(end)
        error('f_ref = %.4g Hz lies outside the sweep range.', f_ref);
    end
    A_ref = interp1(f_sw, A_sw, f_ref, 'pchip');
    h_sw  = A_sw ./ A_ref;                     % h(f_ref) = 1
    modeStr = sprintf('relative (h = 1 at f_{ref} = %.4g kHz)', f_ref/1e3);
end

%% 3) Interpolate h(f) onto the noise grid and correct
% pchip on log(h): shape-preserving, no overshoot, and h stays positive.
h_n    = exp(interp1(f_sw, log(h_sw), f_n, 'pchip', NaN));  % NaN outside
S_corr = S_plot ./ h_n;                                     % input-referred

%% 4) Characteristic numbers of the amplifier response
hPk = A_sw ./ A_pk;                                 % normalized to peak
ENBW = trapz(f_sw, hPk.^2);                         % [Hz], within sweep
[f3_lo, f3_hi] = threeDBpoints(f_sw, hPk);

%% 5) Integrated rms noise (sum of PSD over the band)
band   = [max(cfg.intBand(1), f_sw(1)), min([cfg.intBand(2), f_sw(end), f_n(end)])];
inBand = f_n >= band(1) & f_n <= band(2) & isfinite(S_corr);
fB     = f_n(inBand);
Vcum_plot = sqrt(cumtrapz(fB, S_plot(inBand).^2));   % [nV rms]
Vcum_corr = sqrt(cumtrapz(fB, S_corr(inBand).^2));   % [nV rms]

%% 6) Log-binned spectra for display (mean of PSD per bin, then sqrt)
edges    = logspace(log10(cfg.fBinMin), log10(f_n(end)), cfg.nBins + 1);
fCenters = sqrt(edges(1:end-1) .* edges(2:end)).';  % geometric centers
[Sb_plot, Sm_plot] = logBinASD(f_n, S_plot, edges);
[Sb_corr, Sm_corr] = logBinASD(f_n, S_corr, edges);

%% 7) Summary
fprintf('Gain correction mode     : %s\n', strrep(strrep(modeStr,'_{',''),'}',''));
fprintf('Sweep range              : %.4g kHz - %.4g MHz (%d pts)\n', ...
        f_sw(1)/1e3, f_sw(end)/1e6, numel(f_sw));
fprintf('Sweep peak               : %.4g kHz, A = %.4g mVpp\n', f_pk/1e3, 1e3*A_pk);
if sweepIsAbsolute && isempty(cfg.V_drive_pp)
    fprintf('  -> G0 = %.4g at the peak implies V_drive = %.4g mVpp (consistency check)\n', ...
            cfg.G0, 1e3*A_pk/cfg.G0);
end
fprintf('-3 dB band               : %.4g kHz - %.4g kHz\n', f3_lo/1e3, f3_hi/1e3);
fprintf('ENBW (rel. peak, in sweep): %.4g kHz\n', ENBW/1e3);
fprintf('Correction 1/h           : %.3g (min) ... %.3g (max) on the noise grid\n', ...
        min(1./h_n), max(1./h_n));
fprintf('Integrated rms, %.4g kHz - %.4g MHz:\n', band(1)/1e3, band(2)/1e6);
fprintf('   scalar-gain (as plotted): %.4g uV rms\n', Vcum_plot(end)/1e3);
fprintf('   gain-corrected          : %.4g uV rms\n', Vcum_corr(end)/1e3);

%% 8) Plots
cPlot = [0.00 0.45 0.74];  cCorr = [0.85 0.33 0.10];  cRaw = [0.93 0.75 0.68];
figH = figure('Name', 'Gain-corrected noise spectral density', ...
              'Color', 'w', 'Position', [100 80 900 950]);
tl = tiledlayout(figH, 3, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
[~, nNoise, eNoise] = fileparts(cfg.noiseFig);
[~, nSweep, eSweep] = fileparts(cfg.sweepFig);
title(tl, sprintf('%s%s  /  %s%s', nNoise, eNoise, nSweep, eSweep), ...
      'Interpreter', 'none', 'FontWeight', 'bold');

% (a) Relative gain and correction factor
ax1 = nexttile(tl);
yyaxis(ax1, 'left');
fFine = logspace(log10(f_sw(1)), log10(f_sw(end)), 2000).';
plot(ax1, f_sw, h_sw, 'o', 'MarkerSize', 3, 'Color', cPlot, ...
     'DisplayName', 'MFLI sweep'); hold(ax1, 'on');
plot(ax1, fFine, exp(interp1(f_sw, log(h_sw), fFine, 'pchip')), '-', ...
     'Color', cPlot, 'LineWidth', 1.2, 'DisplayName', 'pchip interpolation');
ylabel(ax1, 'h(f) = |G(f)| / G_0');
yyaxis(ax1, 'right');
plot(ax1, fFine, 1 ./ exp(interp1(f_sw, log(h_sw), fFine, 'pchip')), '--', ...
     'Color', cCorr, 'LineWidth', 1.2, 'DisplayName', 'correction 1/h');
ylabel(ax1, '1/h(f)');
ax1.YAxis(1).Color = cPlot;  ax1.YAxis(2).Color = cCorr;
set(ax1, 'XScale', 'log'); grid(ax1, 'on'); box(ax1, 'on');
if isfinite(f_ref), xline(ax1, f_ref, ':k', 'f_{ref}', 'HandleVisibility', 'off'); end
f3 = [f3_lo f3_hi];  f3 = f3(isfinite(f3));
if ~isempty(f3)
    xline(ax1, f3, ':', repmat({'-3 dB'}, size(f3)), 'Color', [0.4 0.4 0.4], ...
          'HandleVisibility', 'off');
end
xlim(ax1, [cfg.fBinMin, f_n(end)]);
xlabel(ax1, 'Frequency (Hz)');
legend(ax1, 'Location', 'south');
title(ax1, sprintf('(a) Amplifier response, ENBW = %.0f kHz', ENBW/1e3));

% (b) Noise spectral density: scalar-gain vs frequency-dependent gain
ax2 = nexttile(tl);
plot(ax2, f_n, S_corr, '-', 'Color', cRaw, 'DisplayName', 'corrected (raw bins)');
hold(ax2, 'on');
plot(ax2, fCenters, Sb_plot, '-', 'Color', cPlot, 'LineWidth', 1.3, ...
     'DisplayName', sprintf('scalar gain G_0 = %.3g (log-binned)', cfg.G0));
plot(ax2, fCenters, Sb_corr, '-', 'Color', cCorr, 'LineWidth', 1.6, ...
     'DisplayName', 'gain-corrected |G(f)| (log-binned)');
plot(ax2, fCenters, Sm_corr, ':', 'Color', 'k', 'LineWidth', 1.1, ...
     'DisplayName', 'gain-corrected, bin median (spur-robust)');
set(ax2, 'XScale', 'log', 'YScale', 'log'); grid(ax2, 'on'); box(ax2, 'on');
xlim(ax2, [cfg.fBinMin, f_n(end)]);
xlabel(ax2, 'Frequency (Hz)');
ylabel(ax2, 'Input-referred ASD (nV/\surd{Hz})');
legend(ax2, 'Location', 'southwest');
title(ax2, '(b) Input-referred noise spectral density');

% (c) Cumulative integrated rms noise
ax3 = nexttile(tl);
plot(ax3, fB, Vcum_plot/1e3, '-', 'Color', cPlot, 'LineWidth', 1.3, ...
     'DisplayName', 'scalar gain'); hold(ax3, 'on');
plot(ax3, fB, Vcum_corr/1e3, '-', 'Color', cCorr, 'LineWidth', 1.6, ...
     'DisplayName', 'gain-corrected');
set(ax3, 'XScale', 'log'); grid(ax3, 'on'); box(ax3, 'on');
xlim(ax3, [cfg.fBinMin, f_n(end)]);
xlabel(ax3, 'Frequency (Hz)');
ylabel(ax3, 'V_{rms}(f_{lo} \rightarrow f) (\muV)');
legend(ax3, 'Location', 'northwest');
title(ax3, sprintf('(c) Cumulative rms noise from %.3g kHz', band(1)/1e3));
linkaxes([ax1 ax2 ax3], 'x');

%% 9) Save
if cfg.saveResults
    [outDir, base] = fileparts(cfg.noiseFig);
    results = struct('f_Hz', f_n, 'S_plot_nVrtHz', S_plot, ...
        'S_corr_nVrtHz', S_corr, 'h', h_n, 'f_sweep_Hz', f_sw, ...
        'h_sweep', h_sw, 'f_ref_Hz', f_ref, 'ENBW_Hz', ENBW, ...
        'f3dB_Hz', [f3_lo f3_hi], 'fBinCenters_Hz', fCenters, ...
        'Sbin_plot', Sb_plot, 'Sbin_corr', Sb_corr, 'Smed_corr', Sm_corr, ...
        'Vrms_band_Hz', band, 'Vrms_plot_nV', Vcum_plot(end), ...
        'Vrms_corr_nV', Vcum_corr(end), 'cfg', cfg);
    % matFile = fullfile(outDir, [base '_gainCorrected.mat']);
    figFile = fullfile(outDir, [base '_gainCorrected.fig']);
    save(matFile, '-struct', 'results', '-v7.3');
    savefig(figH, figFile);
    fprintf('Saved:\n  %s\n  %s\n', matFile, figFile);
end

%% ========================= LOCAL FUNCTIONS ===============================
function [x, y, ylab] = readFigTraces(figFile)
% READFIGTRACES  Open a .fig invisibly and return, for every axes, the
% XData/YData of its longest data object and the axes' y-label text.
    fig = openfig(figFile, 'invisible');
    cleanupObj = onCleanup(@() close(fig));          %#ok<NASGU>
    axList = findobj(fig, 'Type', 'axes');
    nAx  = numel(axList);
    x    = cell(nAx, 1);  y = cell(nAx, 1);  ylab = strings(nAx, 1);
    for k = 1:nAx
        objs = findobj(axList(k), '-property', 'YData');
        if isempty(objs), continue; end
        nPts = arrayfun(@(o) numel(o.YData), objs);
        [~, iMax] = max(nPts);
        x{k} = double(objs(iMax).XData(:));
        y{k} = double(objs(iMax).YData(:));
        ylab(k) = strjoin(string(axList(k).YLabel.String), ' ');
    end
    isEmpty = cellfun(@isempty, y);
    x(isEmpty) = [];  y(isEmpty) = [];  ylab(isEmpty) = [];
end

function [S_mean, S_med] = logBinASD(f, S, edges)
% LOGBINASD  Bin an ASD into the given frequency edges.
%   S_mean = sqrt(<S^2>) per bin: averages power, so it preserves the
%            integrated noise (use this one for noise budgets).
%   S_med  = median(S) per bin: ignores narrow spurs and shows the
%            broadband floor.
    nB  = numel(edges) - 1;
    idx = discretize(f, edges);
    ok  = ~isnan(idx) & isfinite(S);
    idx = idx(ok);  S = S(ok);
    pSum = accumarray(idx, S.^2, [nB 1]);
    cnt  = accumarray(idx, 1,    [nB 1]);
    S_mean = sqrt(pSum ./ cnt);
    S_mean(cnt == 0) = NaN;
    S_med = accumarray(idx, S, [nB 1], @median, NaN);
end

function [fLo, fHi] = threeDBpoints(f, hn)
% THREEDBPOINTS  Lower/upper -3 dB (1/sqrt(2)) crossings of the normalized
% response hn(f), linearly interpolated between grid points. NaN if the
% response does not cross inside the sweep.
    thr = 1/sqrt(2);
    iLo = find(hn >= thr, 1, 'first');
    iHi = find(hn >= thr, 1, 'last');
    fLo = NaN;  fHi = NaN;
    if iLo > 1
        fLo = f(iLo-1) + (thr - hn(iLo-1)) * (f(iLo) - f(iLo-1)) / (hn(iLo) - hn(iLo-1));
    end
    if iHi < numel(hn)
        fHi = f(iHi) + (thr - hn(iHi)) * (f(iHi+1) - f(iHi)) / (hn(iHi+1) - hn(iHi));
    end
end
