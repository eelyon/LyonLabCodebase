function pr = projectOnOff(Xon, Yon, Xoff, Yoff, varargin)
%PROJECTONOFF  Separation of 'on' and 'off' lock-in data along the axis that
%joins the two cluster means in the IQ (X,Y) plane.
%
%   pr = projectOnOff(Xon, Yon, Xoff, Yoff)
%   pr = projectOnOff(Xon, Yon, Xoff, Yoff, 'Plot', true)
%
%   Works for any two sets of samples:
%     * the plateau points of a gate sweep (this is what onOffDelta uses), or
%     * two single-shot time traces recorded at fixed 'on' and 'off' gate
%       voltages (MATLAB equivalent of the Python projection code).
%
%   Method
%     mu_on, mu_off : cluster means [X Y]
%     delta = mu_on - mu_off,     dV_rms = |delta|
%     u     = delta/|delta|       (unit vector, off -> on)
%     p     = X*u(1) + Y*u(2)     (signal channel: all of the state contrast)
%     q     = -X*u(2) + Y*u(1)    (perpendicular channel: noise only)
%
%   Output fields (input units, i.e. V_rms if X,Y are in V_rms)
%     dV_rms       change in signal between on and off, |mu_on - mu_off|
%     dV_rms_err   standard error of dV_rms, sqrt(sOn^2/nOn + sOff^2/nOff)
%     delta        [dX dY] = mu_on - mu_off
%     u, v         unit vectors along / perpendicular to delta
%     phi_deg      angle of u in the IQ plane (deg)
%     muOn, muOff  cluster means [X Y]
%     pOn, pOff    projections onto u (the scalar to threshold on)
%     qOn, qOff    projections onto v
%     sOn, sOff    std of pOn, pOff (N-1 normalisation)
%     sqOn, sqOff  std of qOn, qOff
%     snr          dV_rms / sqrt((sOn^2 + sOff^2)/2)
%     vthresh      threshold on p maximising F_vis (empirical, no Gaussian model)
%     eOn, eOff    P(on read as off), P(off read as on) at vthresh
%     F_vis        1 - eOn - eOff
%     F_avg        1 - (eOn + eOff)/2
%     nOn, nOff    number of samples

ip = inputParser;
ip.FunctionName = 'projectOnOff';
addParameter(ip, 'Plot', false, @(x) islogical(x) || isnumeric(x));
addParameter(ip, 'Scale', 1e6, @(x) isscalar(x) && x > 0);      % V -> uV for plots
addParameter(ip, 'Unit', '\muV_{rms}', @(s) ischar(s) || isstring(s));
addParameter(ip, 'Label', '', @(s) ischar(s) || isstring(s));   % plain text, e.g. 'Guard2_24400'
addParameter(ip, 'WindowStyle', 'docked', @(s) any(strcmpi(char(s), {'docked', 'normal'})));
parse(ip, varargin{:});
opt = ip.Results;
opt.Label = strrep(char(opt.Label), '\_', '_');

Xon = Xon(:);  Yon = Yon(:);  Xoff = Xoff(:);  Yoff = Yoff(:);
assert(numel(Xon) == numel(Yon) && numel(Xoff) == numel(Yoff), ...
    'projectOnOff: X and Y of each state must have the same length.');
nOn = numel(Xon);  nOff = numel(Xoff);
assert(nOn >= 2 && nOff >= 2, 'projectOnOff: need at least 2 samples per state.');

% ---- cluster means and separation axis --------------------------------
muOn  = [mean(Xon),  mean(Yon)];
muOff = [mean(Xoff), mean(Yoff)];
delta = muOn - muOff;
D     = norm(delta);
assert(D > 0, 'projectOnOff: on and off means coincide; no separation axis.');
u = delta / D;            % off -> on
v = [-u(2), u(1)];        % perpendicular (noise-only) axis

% ---- projections (vectorised) ------------------------------------------
pOn  = Xon  * u(1) + Yon  * u(2);
pOff = Xoff * u(1) + Yoff * u(2);
qOn  = Xon  * v(1) + Yon  * v(2);
qOff = Xoff * v(1) + Yoff * v(2);

sOn  = std(pOn,  0);   sOff  = std(pOff, 0);
sqOn = std(qOn,  0);   sqOff = std(qOff, 0);

% ---- optimum threshold (empirical CDFs, O(N log N)) --------------------
% Classify p > vthresh as 'on'. Because u points off -> on, mean(pOn) > mean(pOff).
vals = [pOn; pOff];
isOnLab = [true(nOn, 1); false(nOff, 1)];
[vals, k] = sort(vals);
isOnLab = isOnLab(k);
eOnAll  = cumsum(isOnLab) / nOn;              % on samples <= vals(i)
eOffAll = (nOff - cumsum(~isOnLab)) / nOff;   % off samples  > vals(i)
Fall    = 1 - eOnAll - eOffAll;
[Fvis, i] = max(Fall(1:end-1));               % threshold between two samples
vthresh = 0.5 * (vals(i) + vals(i+1));

% ---- pack ---------------------------------------------------------------
pr = struct();
pr.dV_rms     = D;
pr.dV_rms_err = sqrt(sOn^2 / nOn + sOff^2 / nOff);
pr.delta      = delta;
pr.u          = u;
pr.v          = v;
pr.phi_deg    = atan2d(u(2), u(1));
pr.muOn       = muOn;
pr.muOff      = muOff;
pr.pOn = pOn;  pr.pOff = pOff;  pr.qOn = qOn;  pr.qOff = qOff;
pr.sOn = sOn;  pr.sOff = sOff;  pr.sqOn = sqOn; pr.sqOff = sqOff;
pr.snr        = D / sqrt((sOn^2 + sOff^2) / 2);
pr.vthresh    = vthresh;
pr.eOn        = eOnAll(i);
pr.eOff       = eOffAll(i);
pr.F_vis      = Fvis;
pr.F_avg      = 1 - (pr.eOn + pr.eOff) / 2;
pr.nOn = nOn;  pr.nOff = nOff;

% ---- optional histogram plot (time-trace use) ---------------------------
if opt.Plot
    sc = opt.Scale;  un = char(opt.Unit);
    [~, edges] = histcounts([pOn; pOff] * sc);
    figure('Color', 'w', 'Name', strtrim(['projectOnOff ' opt.Label]), ...
        'WindowStyle', lower(char(opt.WindowStyle)));
    subplot(1, 2, 1); hold on; box on; grid on;
    plot(Xoff * sc, Yoff * sc, '.', 'Color', [0.10 0.25 0.85], 'MarkerSize', 4);
    plot(Xon  * sc, Yon  * sc, '.', 'Color', [0.85 0.10 0.10], 'MarkerSize', 4);
    quiver(muOff(1) * sc, muOff(2) * sc, delta(1) * sc, delta(2) * sc, 0, ...
        'k', 'LineWidth', 2, 'MaxHeadSize', 0.3);
    axis equal;
    xlabel(['X (' un ')']); ylabel(['Y (' un ')']);
    legend({'off', 'on', '\Delta'}, 'Location', 'best');
    title(sprintf('|\\DeltaV| = %.4g \\pm %.2g %s', D * sc, pr.dV_rms_err * sc, un));

    subplot(1, 2, 2); hold on; box on; grid on;
    histogram(pOff * sc, edges, 'FaceColor', [0.10 0.25 0.85], 'FaceAlpha', 0.5);
    histogram(pOn  * sc, edges, 'FaceColor', [0.85 0.10 0.10], 'FaceAlpha', 0.5);
    xline(vthresh * sc, 'k--', 'LineWidth', 1.2);
    xlabel(['Projected signal p (' un ')']); ylabel('Counts');
    legend({'off', 'on', 'threshold'}, 'Location', 'best');
    title(sprintf('SNR = %.2f, F_{vis} = %.2f %%', pr.snr, 100 * Fvis));
    if ~isempty(opt.Label)
        sgtitle(strrep(opt.Label, '_', '\_'));
    end
end
end
