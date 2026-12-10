function res = onOffDelta(V, X, Y, varargin)
%ONOFFDELTA  Change in lock-in signal (V_rms) between the 'off' and 'on'
%states of a gate-voltage sweep, measured along the on/off separation axis
%in the IQ plane.
%
%   res = onOffDelta(V, X, Y)
%   res = onOffDelta(V, X, Y, 'OnSide', 'high', 'OnMode', 'extremum', 'Plot', true)
%   res = onOffDelta(V, X, Y, 'OffRange', [-2.4 -1.8], 'OnRange', [-0.6 -0.4])
%
%   Inputs
%     V   gate voltages (V), any order
%     X   in-phase lock-in signal (V_rms)
%     Y   quadrature lock-in signal (V_rms)
%
%   Options (name/value)
%     'OnSide'   'high' (default) : 'on' is the high-gate-voltage side of the step
%                'low'            : 'on' is the low-gate-voltage side
%     'OnMode'   how the on and off values are taken:
%                'extremum' (default) both states from windows around the
%                          extremes of the smoothed projection: the minimum
%                          on the off side and the maximum on the on side
%                'auto'    off: plateau; on: 'peak' if the signal turns back
%                          after the step (see 'TurnSigma'), else 'plateau'
%                'peak'    off: plateau; on: points around the maximum
%                'plateau' off and on: points with |V - V0| > K*w
%     'SmoothWidth' boxcar (moving-mean) width in V used to locate the
%                extremes in 'extremum' mode (default 0.2 V)
%     'WindowWidth' width in V of the window of raw points averaged around
%                each extreme in 'extremum' mode (default 0.4 V)
%                Widths are converted to an odd number of points (>= 3) using
%                the sweep step: 0.1 V step -> 3 and 5 points, 0.05 V -> 5 and 9.
%     'PeakPts'  points averaged around the maximum, 'auto'/'peak' (default 7)
%     'SmoothPts' moving-mean span to locate the maximum, 'auto'/'peak' (default 5)
%     'TurnSigma' 'auto' only: turn-back is detected if the far end of the sweep
%                lies more than TurnSigma standard errors below the peak (default 3)
%     'K'        plateau margin in units of the step width w (default 3).
%                off plateau: V < V0 - K*w (K = 3 -> step < 5 % complete)
%     'OnRange', 'OffRange'  [Vmin Vmax] to set a state by hand (overrides auto).
%     'MinPts'   minimum points per plateau (default 3). If an automatic
%                plateau has fewer, the outer quarter of the sweep is used
%                instead and a warning is issued.
%     'Plot'     true (default) / false
%     'WindowStyle' 'docked' (default, tab in the Figures window) / 'normal'
%     'Verbose'  true (default) / false : print a summary
%     'Label'    plain text used in the figure name/title and printout, e.g.
%                the file name ('Guard1_1378'). Underscores
%                are shown literally (escaped for TeX automatically).
%
%   Algorithm
%     1) Fit the complex signal Z = X + iY with a logistic step
%            Z(V) = Z_low + dZ * s(V),   s(V) = 1 / (1 + exp(-(V - V0)/w))
%        Z_low and dZ enter linearly and are solved in closed form for each
%        (V0, w) (variable projection); (V0, w) come from a coarse grid
%        search refined by fminsearch. No toolboxes needed. V0 splits the
%        sweep into an off side and an on side; the fit also gives the
%        starting direction u.
%     2) 'extremum' mode (default): project every point on u, p = (z - mu_off).u,
%        smooth p with a boxcar of SmoothWidth, find the minimum on the off
%        side and the maximum on the on side, and average the raw points in
%        a window of WindowWidth around each. u is updated from the two
%        window means and the search repeated until the windows are stable.
%        Averaging raw points (rather than reading the smoothed extreme)
%        avoids most of the upward bias of taking the extreme of noisy data.
%     2') 'auto'/'peak'/'plateau': off plateau V < V0 - K*w; on state from a
%        plateau or a PeakPts window around the maximum (with a turn-back
%        test in 'auto'; in 'peak' mode the step fit is redone on the rising
%        side and accepted only if that step is complete before the peak).
%     3) projectOnOff on the on/off points: delta = mu_on - mu_off,
%        dV_rms = |delta|, u = delta/|delta|, p = [X Y]*u.
%
%   Main outputs (V_rms)
%     res.dV_rms, res.dV_rms_err  |mu_on - mu_off| +- std. error
%     res.onMode                  'extremum', 'peak', 'plateau' or 'manual'
%     res.Vpeak, res.Vmin         mean gate voltage of the on (max) and off (min)
%                                 windows ('extremum'; Vpeak also in 'peak')
%     res.windowPts               [smoothing points, window points] used
%     res.turn                    turn-back test ('auto'/'peak'): .detected, .drop, .drop_err, .sigma
%     res.fit.dZ, res.fit.dZ_err  step-fit amplitude (rising side only in peak mode)
%     res.fitSource               which fit res.fit is ('whole sweep' / 'rising side')
%     res.fitAll                  step fit of the whole sweep
%     res.delta, res.u, res.phi_deg   separation vector and its direction
%     res.snr                     |delta| / pooled spread along u
%     res.dMag_naive              mean|Z|_on - mean|Z|_off (for comparison only)
%     res.p, res.q, res.pSmooth   every point projected on u (0 = off mean),
%                                 on the perpendicular axis, and p smoothed
%     res.isOn, res.isOff         masks of the points used (on the sorted V)
%     res.proj                    full projectOnOff output
%
%   See also PROJECTONOFF, LOADSWEEPFIG.

ip = inputParser;
ip.FunctionName = 'onOffDelta';
addParameter(ip, 'OnSide',    'high', @(s) any(strcmpi(char(s), {'high', 'low'})));
addParameter(ip, 'OnMode',    'extremum', @(s) any(strcmpi(char(s), {'extremum', 'auto', 'peak', 'plateau'})));
addParameter(ip, 'SmoothWidth', 0.2, @(x) isscalar(x) && x > 0);
addParameter(ip, 'WindowWidth', 0.4, @(x) isscalar(x) && x > 0);
addParameter(ip, 'PeakPts',    7,     @(x) isscalar(x) && x >= 1);
addParameter(ip, 'SmoothPts',  5,     @(x) isscalar(x) && x >= 1);
addParameter(ip, 'TurnSigma',  3,     @(x) isscalar(x) && x > 0);
addParameter(ip, 'K',          3,     @(x) isscalar(x) && x > 0);
addParameter(ip, 'OnRange',    [],    @(x) isempty(x) || numel(x) == 2);
addParameter(ip, 'OffRange',   [],    @(x) isempty(x) || numel(x) == 2);
addParameter(ip, 'MinPts',     3,     @(x) isscalar(x) && x >= 2);
addParameter(ip, 'Plot',       true,  @(x) islogical(x) || isnumeric(x));
addParameter(ip, 'Verbose',    false,  @(x) islogical(x) || isnumeric(x));
addParameter(ip, 'Label',      '',    @(s) ischar(s) || isstring(s));
addParameter(ip, 'WindowStyle', 'docked', @(s) any(strcmpi(char(s), {'docked', 'normal'})));
parse(ip, varargin{:});
opt = ip.Results;
opt.Label  = strrep(char(opt.Label), '\_', '_');   % accept pre-escaped labels too
opt.OnMode = lower(char(opt.OnMode));

% ---- clean and sort ------------------------------------------------------
V = double(V(:));  X = double(X(:));  Y = double(Y(:));
assert(numel(V) == numel(X) && numel(X) == numel(Y), ...
    'onOffDelta: V, X and Y must have the same number of points.');
ok = isfinite(V) & isfinite(X) & isfinite(Y);
V = V(ok);  X = X(ok);  Y = Y(ok);
[V, idx] = sort(V);
X = X(idx);  Y = Y(idx);
N = numel(V);
assert(N >= 2 * opt.MinPts + 2, 'onOffDelta: too few points (%d) for a step fit.', N);

% Oriented voltage axis: the 'on' side is always at large t.
if strcmpi(opt.OnSide, 'high'), sgn = +1; else, sgn = -1; end
t = sgn * V;
if sgn > 0, ordT = (1:N).'; else, ordT = (N:-1:1).'; end   % indices in ascending t
dVstep = median(diff(unique(V)));                 % sweep step (V)
ks = widthToPts(opt.SmoothWidth, dVstep);         % 'extremum': smoothing points
kw = widthToPts(opt.WindowWidth, dVstep);         % 'extremum': window points

% ---- 1) step fit on the whole sweep ---------------------------------------
fitAll = fitStep(V, X, Y);
fit    = fitAll;
fitSource = 'whole sweep';

% ---- 2) off plateau and initial axis ---------------------------------------
src = struct('on', '', 'off', '');
[isOff, src.off] = offPlateau(V, t, ordT, fit, sgn, opt);
muOff = [mean(X(isOff)), mean(Y(isOff))];
u0 = sgn * [fit.dX, fit.dY];
u0 = u0 / max(norm(u0), realmin);

% ---- 3) peak search + 4) turn-back test -----------------------------------
pk = struct('ok', false);
turn = struct('detected', false, 'drop', NaN, 'drop_err', NaN, 'sigma', NaN);
if isempty(opt.OnRange) && any(strcmpi(opt.OnMode, {'auto', 'peak'}))
    pk = findPeak(X, Y, t, ordT, muOff, u0, sgn * fit.V0, opt);
    if pk.ok
        turn = turnTest(X, Y, ordT, muOff, pk, opt);
    end
end

if strcmpi(opt.OnMode, 'extremum') && ~(~isempty(opt.OnRange) && ~isempty(opt.OffRange))
    onMode = 'extremum';
elseif ~isempty(opt.OnRange)
    onMode = 'manual';
elseif strcmpi(opt.OnMode, 'peak') || (strcmpi(opt.OnMode, 'auto') && turn.detected)
    onMode = 'peak';
    if ~pk.ok
        warning('onOffDelta:noPeak', 'No usable peak on the ''on'' side; using plateau mode.');
        onMode = 'plateau';
    end
else
    onMode = 'plateau';
end

switch onMode
    case 'extremum'
        % Minimum window on the off side, maximum window on the on side of V0
        % (whole-sweep fit); a state given by OnRange/OffRange stays manual.
        t0 = sgn * fitAll.V0;
        manOn  = ~isempty(opt.OnRange);
        manOff = ~isempty(opt.OffRange);          % isOff is then already manual
        if manOn
            isOn = V >= min(opt.OnRange) & V <= max(opt.OnRange);
            src.on = 'manual';
        end
        u = u0;  ref = muOff;  prevKey = [];  okExt = true;
        for it = 1:20
            if manOn,  wOn  = find(isOn);
            else,      wOn  = extremeWindow(X, Y, t, ordT, ref, u, t0, +1, ks, kw);
            end
            if manOff, wOff = find(isOff);
            else,      wOff = extremeWindow(X, Y, t, ordT, ref, u, t0, -1, ks, kw);
            end
            if isempty(wOn) || isempty(wOff), okExt = false; break; end
            muOnW  = [mean(X(wOn)),  mean(Y(wOn))];
            muOffW = [mean(X(wOff)), mean(Y(wOff))];
            d = muOnW - muOffW;
            if norm(d) == 0, okExt = false; break; end
            u = d / norm(d);  ref = muOffW;
            key = [wOn(:); -1; wOff(:)];
            if isequal(key, prevKey), break; end
            prevKey = key;
        end
        if okExt
            isOn  = false(N, 1);  isOn(wOn)   = true;
            isOff = false(N, 1);  isOff(wOff) = true;
            if ~manOn,  src.on  = sprintf('max window, %d pts', numel(wOn));  end
            if ~manOff, src.off = sprintf('min window, %d pts', numel(wOff)); end
        else
            warning('onOffDelta:noExtremum', 'Extremum search failed; using plateau mode.');
            onMode = 'plateau';
            if ~manOn, [isOn, src.on] = onPlateau(V, t, ordT, fit, sgn, opt); end
        end

    case 'manual'
        isOn = V >= min(opt.OnRange) & V <= max(opt.OnRange);
        src.on = 'manual';

    case 'peak'
        % The peak is searched beyond the step centre of the WHOLE-sweep fit,
        % in both passes. (A rising-side fit can put V0 at the peak itself when
        % the signal rises gradually with no flat part before the peak.)
        t0 = sgn * fitAll.V0;
        % Refit the step on the rising side only (up to the end of the peak
        % window); accept it only if that step is complete before the peak.
        rising = t <= max(t(pk.win));
        if nnz(rising) >= 2 * opt.MinPts + 2
            fitR = fitStep(V(rising), X(rising), Y(rising));
            if sgn * fitR.V0 + opt.K * fitR.w <= mean(t(pk.win))
                fit = fitR;
                fitSource = 'rising side';
                [isOff, src.off] = offPlateau(V, t, ordT, fit, sgn, opt);
                muOff = [mean(X(isOff)), mean(Y(isOff))];
            else
                fitSource = 'whole sweep (rising-side fit rejected: step not complete before the peak)';
            end
        end
        u1 = pk.muOn - muOff;
        pk = findPeak(X, Y, t, ordT, muOff, u1 / norm(u1), t0, opt);
        if pk.ok
            turn = turnTest(X, Y, ordT, muOff, pk, opt);
            isOn = false(N, 1);
            isOn(pk.win) = true;
            src.on = sprintf('peak, %d pts', numel(pk.win));
        else
            warning('onOffDelta:noPeak', 'Peak search failed after refit; using plateau mode.');
            onMode = 'plateau';
            [isOn, src.on] = onPlateau(V, t, ordT, fit, sgn, opt);
        end

    case 'plateau'
        [isOn, src.on] = onPlateau(V, t, ordT, fit, sgn, opt);
end
fit.delta = sgn * [fit.dX, fit.dY];      % on - off from the step fit

assert(~any(isOn & isOff), 'onOffDelta: on and off points overlap.');
assert(nnz(isOn) >= 2 && nnz(isOff) >= 2, 'onOffDelta: need >= 2 points per state.');

if fit.dZ < 3 * fit.dZ_err
    warning('onOffDelta:weakStep', ...
        'Step amplitude is < 3 sigma (%.3g +- %.3g V_rms): no clear transition.', ...
        fit.dZ, fit.dZ_err);
end

% ---- 5) projection onto the on/off separation axis -------------------------
pr = projectOnOff(X(isOn), Y(isOn), X(isOff), Y(isOff));
u = pr.u;  v = pr.v;  muOff = pr.muOff;
p = (X - muOff(1)) * u(1) + (Y - muOff(2)) * u(2);   % 0 at off mean, dV_rms at on mean
q = (X - muOff(1)) * v(1) + (Y - muOff(2)) * v(2);

% naive magnitude difference (for comparison only)
magOn  = hypot(X(isOn),  Y(isOn));
magOff = hypot(X(isOff), Y(isOff));

% ---- pack ------------------------------------------------------------------
res = struct();
res.dV_rms     = pr.dV_rms;
res.dV_rms_err = pr.dV_rms_err;
res.onMode     = onMode;
res.turn       = turn;
res.Vpeak      = NaN;
res.Vmin       = NaN;
if any(strcmp(onMode, {'peak', 'extremum'})), res.Vpeak = mean(V(isOn)); end
if strcmp(onMode, 'extremum'), res.Vmin = mean(V(isOff)); end
res.windowPts  = [ks, kw];
res.delta      = pr.delta;
res.u          = u;
res.phi_deg    = pr.phi_deg;
res.snr        = pr.snr;
res.muOn       = pr.muOn;
res.muOff      = pr.muOff;
res.dMag_naive = mean(magOn) - mean(magOff);
res.fit        = fit;
res.fitAll     = fitAll;
res.fitSource  = fitSource;
res.V = V;  res.X = X;  res.Y = Y;
res.p = p;  res.q = q;
if strcmp(onMode, 'extremum'), res.pSmooth = movmean(p, ks); else, res.pSmooth = movmean(p, opt.SmoothPts); end
res.isOn = isOn;  res.isOff = isOff;
res.onVrange  = [min(V(isOn)),  max(V(isOn))];
res.offVrange = [min(V(isOff)), max(V(isOff))];
res.plateauSource = src;
res.proj  = pr;
res.opts  = opt;

% ---- printout ----------------------------------------------------------------
if opt.Verbose
    fitNote = sprintf(' [fit: %s]', fitSource);
    fprintf('\n--- onOffDelta %s ---\n', opt.Label);
    fprintf('step centre V0          = %+.3f +- %.3f V,  w = %.3f V  (10-90 %% width %.3f V)%s\n', ...
        fit.V0, fit.V0_err, fit.w, 2 * log(9) * fit.w, fitNote);
    if isfinite(turn.drop)
        fprintf('turn-back after peak    = %.4f +- %.4f uV_rms (%.1f sigma) -> %s\n', ...
            1e6 * turn.drop, 1e6 * turn.drop_err, turn.sigma, yesno(turn.detected));
    end
    fprintf('mode                    = %s\n', onMode);
    if strcmp(onMode, 'extremum')
        fprintf('smoothing / window      = %d pts (%.2f V) / %d pts (%.2f V), sweep step %.3f V\n', ...
            ks, (ks - 1) * dVstep, kw, (kw - 1) * dVstep, dVstep);
    end
    fprintf('off points [%s]: V in [%+.3f, %+.3f] V, N = %d\n', src.off, res.offVrange, nnz(isOff));
    fprintf('on  points [%s]: V in [%+.3f, %+.3f] V, N = %d\n', src.on,  res.onVrange,  nnz(isOn));
    fprintf('mu_off (X,Y)            = (%+.4f, %+.4f) uV_rms\n', 1e6 * pr.muOff);
    fprintf('mu_on  (X,Y)            = (%+.4f, %+.4f) uV_rms\n', 1e6 * pr.muOn);
    fprintf('delta  (X,Y)            = (%+.4f, %+.4f) uV_rms, angle %.1f deg\n', 1e6 * pr.delta, pr.phi_deg);
    fprintf('|dV| on/off means       = %.4f +- %.4f uV_rms\n', 1e6 * pr.dV_rms, 1e6 * pr.dV_rms_err);
    fprintf('|dV| step-fit amplitude = %.4f +- %.4f uV_rms%s\n', 1e6 * fit.dZ, 1e6 * fit.dZ_err, fitNote);
    fprintf('SNR (spread along u)    = %.2f   [sigma_on = %.4f, sigma_off = %.4f uV_rms]\n', ...
        pr.snr, 1e6 * pr.sOn, 1e6 * pr.sOff);
    fprintf('perpendicular spread    = %.4f (on), %.4f (off) uV_rms\n', 1e6 * pr.sqOn, 1e6 * pr.sqOff);
    fprintf('naive d|Z| (for ref.)   = %+.4f uV_rms\n\n', 1e6 * res.dMag_naive);
end

% ---- plots -------------------------------------------------------------------
if opt.Plot
    plotOnOff(res);
end
end

% =========================================================================
function win = extremeWindow(X, Y, t, ordT, ref, u, t0, side, ks, kw)
% Window of kw points around the extreme of the boxcar-smoothed projection:
% maximum on the on side (side = +1, t > t0), minimum on the off side
% (side = -1, t <= t0). The window is clipped to its own side of t0.
N = numel(X);
nBelow = nnz(t <= t0);
if side > 0, candPos = (nBelow + 1):N; else, candPos = 1:nBelow; end
win = [];
if numel(candPos) < 2, return; end
p  = (X - ref(1)) * u(1) + (Y - ref(2)) * u(2);
ps = movmean(p(ordT), ks);                       % boxcar along t
[~, k] = max(side * ps(candPos));
k  = candPos(k);
h  = floor(kw / 2);
lo = max(candPos(1), k - h);
hi = min(candPos(end), k + h);
win = sort(ordT(lo:hi));
end

% -------------------------------------------------------------------------
function k = widthToPts(width, dVstep)
% Width in volts -> odd number of points (>= 3).
k = max(3, round(width / dVstep) + 1);
if mod(k, 2) == 0, k = k + 1; end
end

% -------------------------------------------------------------------------
function [isOff, src] = offPlateau(V, t, ordT, fit, sgn, opt)
% Off plateau: far from the step centre on the 'off' side (small t).
N = numel(V);
if ~isempty(opt.OffRange)
    isOff = V >= min(opt.OffRange) & V <= max(opt.OffRange);
    src = 'manual';
    return
end
isOff = t < sgn * fit.V0 - opt.K * fit.w;
src = 'auto, step fit';
if nnz(isOff) < opt.MinPts
    nEdge = max(opt.MinPts, floor(N / 4));
    warning('onOffDelta:fewOff', ['Only %d points on the automatic ''off'' plateau ', ...
        '(step not complete inside the sweep?). Using the outer %d points instead.'], ...
        nnz(isOff), nEdge);
    isOff = false(N, 1);
    isOff(ordT(1:nEdge)) = true;
    src = 'fallback, sweep edge';
end
end

% -------------------------------------------------------------------------
function [isOn, src] = onPlateau(V, t, ordT, fit, sgn, opt)
% On plateau: far from the step centre on the 'on' side (large t).
N = numel(V);
isOn = t > sgn * fit.V0 + opt.K * fit.w;
src = 'plateau, step fit';
if nnz(isOn) < opt.MinPts
    nEdge = max(opt.MinPts, floor(N / 4));
    warning('onOffDelta:fewOn', ['Only %d points on the automatic ''on'' plateau ', ...
        '(step not complete inside the sweep?). Using the outer %d points instead.'], ...
        nnz(isOn), nEdge);
    isOn = false(N, 1);
    isOn(ordT(N-nEdge+1:N)) = true;
    src = 'fallback, sweep edge';
end
end

% -------------------------------------------------------------------------
function pk = findPeak(X, Y, t, ordT, muOff, u, t0, opt)
% Maximum separation from the off mean on the 'on' side of the step centre.
% Window of PeakPts points around the maximum of the smoothed projection;
% the axis u is updated from the window mean until the window is stable.
N      = numel(X);
nBelow = nnz(t <= t0);                % candidates are ordT(nBelow+1:end)
pk = struct('ok', false, 'win', [], 'lo', NaN, 'hi', NaN, 'muOn', [NaN NaN], 'u', u);
if N - nBelow < 2
    return
end
h   = floor(opt.PeakPts / 2);
win = [];
for it = 1:20
    p  = (X - muOff(1)) * u(1) + (Y - muOff(2)) * u(2);
    ps = movmean(p(ordT), opt.SmoothPts);           % smoothed along t
    [~, k] = max(ps(nBelow+1:end));
    k  = k + nBelow;                                % position in ordT
    lo = max(nBelow + 1, k - h);
    hi = min(N, k + h);
    newWin = sort(ordT(lo:hi));
    muOn = [mean(X(newWin)), mean(Y(newWin))];
    d = muOn - muOff;
    if norm(d) == 0, return; end
    u = d / norm(d);
    if isequal(newWin, win), break; end
    win = newWin;
end
pk.ok = true;  pk.win = newWin;  pk.lo = lo;  pk.hi = hi;
pk.muOn = muOn;  pk.u = u;
end

% -------------------------------------------------------------------------
function turn = turnTest(X, Y, ordT, muOff, pk, opt)
% Does the signal fall back after the peak? Compare the peak window with
% the same number of points at the far ('on') end of the sweep.
N = numel(X);
turn = struct('detected', false, 'drop', NaN, 'drop_err', NaN, 'sigma', NaN);
nFar = N - pk.hi;                        % points beyond the peak window
if nFar < opt.MinPts
    return                               % peak is at the sweep edge: no turn-back
end
nf     = min(nFar, max(opt.MinPts, numel(pk.win)));
farIdx = ordT(N-nf+1:N);
u = pk.u;
p = (X - muOff(1)) * u(1) + (Y - muOff(2)) * u(2);
pw = p(pk.win);  pf = p(farIdx);
turn.drop     = mean(pw) - mean(pf);
turn.drop_err = sqrt(var(pw) / numel(pw) + var(pf) / numel(pf));
turn.sigma    = turn.drop / max(turn.drop_err, realmin);
turn.detected = turn.sigma > opt.TurnSigma;
end

% -------------------------------------------------------------------------
function s = yesno(tf)
if tf, s = 'turning point, using peak'; else, s = 'not significant'; end
end

% =========================================================================
function fit = fitStep(V, X, Y)
% Logistic step fit of X and Y vs V with shared (V0, w); amplitudes solved
% in closed form for each (V0, w).
N    = numel(V);
span = V(end) - V(1);

% coarse grid (robust starting point, avoids local minima)
V0grid = linspace(V(1), V(end), 101);
wgrid  = span * logspace(-3, -0.5, 30);
best = [Inf, NaN, NaN];
for a = 1:numel(V0grid)
    for b = 1:numel(wgrid)
        ssr = vpSSR(V, X, Y, V0grid(a), wgrid(b));
        if ssr < best(1), best = [ssr, V0grid(a), wgrid(b)]; end
    end
end

% refine; objective normalised so fminsearch tolerances are meaningful
obj  = @(qq) vpSSR(V, X, Y, qq(1), exp(qq(2))) / best(1);
qopt = fminsearch(obj, [best(2), log(best(3))], ...
    optimset('TolX', 1e-9, 'TolFun', 1e-10, 'MaxFunEvals', 4000, 'MaxIter', 4000, 'Display', 'off'));
V0 = qopt(1);  w = exp(qopt(2));
[ssr, cX, cY] = vpSSR(V, X, Y, V0, w);

% covariance from numerical Jacobian of the full 6-parameter model
% q = [V0, log w, X_low, dX, Y_low, dY]
q0  = [V0; log(w); cX(1); cX(2); cY(1); cY(2)];
amp = max(abs([X; Y]));
h   = [1e-6 * span; 1e-6; 1e-6 * amp * ones(4, 1)];
J   = zeros(2 * N, 6);
for i = 1:6
    e = zeros(6, 1);  e(i) = h(i);
    J(:, i) = (stepResid(V, X, Y, q0 + e) - stepResid(V, X, Y, q0 - e)) / (2 * h(i));
end
dof = 2 * N - 6;
s2  = ssr / dof;
cn  = sqrt(sum(J.^2, 1));             % column scaling: params differ by ~1e7
cn(cn == 0) = 1;
Js  = J ./ cn;
C   = s2 * (pinv(Js.' * Js) ./ (cn.' * cn));

dZ = hypot(cX(2), cY(2));
g  = zeros(1, 6);
if dZ > 0, g(4) = cX(2) / dZ;  g(6) = cY(2) / dZ; end

fit = struct();
fit.V0      = V0;
fit.V0_err  = sqrt(max(C(1, 1), 0));
fit.w       = w;
fit.w_err   = w * sqrt(max(C(2, 2), 0));
fit.X_low   = cX(1);  fit.dX = cX(2);
fit.Y_low   = cY(1);  fit.dY = cY(2);
fit.dZ      = dZ;
fit.dZ_err  = sqrt(max(g * C * g.', 0));
fit.sigma   = sqrt(s2);               % rms residual per quadrature
fit.cov     = C;
fit.Vrange  = [V(1), V(end)];       % voltage range used in the fit
Xl = cX(1); dXf = cX(2); Yl = cY(1); dYf = cY(2);
fit.model   = @(vv) deal(Xl + dXf * 0.5 * (1 + tanh((vv - V0) / (2 * w))), ...
                         Yl + dYf * 0.5 * (1 + tanh((vv - V0) / (2 * w))));
end

% -------------------------------------------------------------------------
function [ssr, cX, cY] = vpSSR(V, X, Y, V0, w)
% Closed-form least squares for Z = c0 + c1*s(V) given (V0, w).
s   = 0.5 * (1 + tanh((V - V0) / (2 * w)));
sm  = s - mean(s);
ss  = sm.' * sm;
Xm  = X - mean(X);
Ym  = Y - mean(Y);
if ss < 1e-12               % step lies outside the data: no step term
    bX = 0;  bY = 0;
else
    bX = (sm.' * Xm) / ss;
    bY = (sm.' * Ym) / ss;
end
cX  = [mean(X) - bX * mean(s); bX];
cY  = [mean(Y) - bY * mean(s); bY];
r   = [Xm - bX * sm; Ym - bY * sm];
ssr = r.' * r;
end

% -------------------------------------------------------------------------
function r = stepResid(V, X, Y, q)
s = 0.5 * (1 + tanh((V - q(1)) / (2 * exp(q(2)))));
r = [X - (q(3) + q(4) * s); Y - (q(5) + q(6) * s)];
end

% -------------------------------------------------------------------------
function plotOnOff(res)
sc   = 1e6;                          % V -> uV
V = res.V;  X = res.X;  Y = res.Y;  p = res.p;  q = res.q;
isOn = res.isOn;  isOff = res.isOff;  isMid = ~isOn & ~isOff;
u = res.u;  v = res.proj.v;  muOff = res.muOff;  fit = res.fit;
isPeak = strcmp(res.onMode, 'peak');

Vf = linspace(fit.Vrange(1), fit.Vrange(2), 400).';   % fit drawn only where it was fitted
[Xf, Yf] = fit.model(Vf);
pf = (Xf - muOff(1)) * u(1) + (Yf - muOff(2)) * u(2);
qf = (Xf - muOff(1)) * v(1) + (Yf - muOff(2)) * v(2);

cOn = [0.85 0.10 0.10];  cOff = [0.10 0.25 0.85];  cMid = [0.60 0.60 0.60];
cX  = [0.00 0.45 0.74];  cY   = [0.85 0.33 0.10];
isExt = strcmp(res.onMode, 'extremum');
offName = 'off';
if isPeak
    onName = 'on (peak)';
elseif isExt
    onName = 'on (max window)';
    if ~strcmp(res.plateauSource.off, 'manual'), offName = 'off (min window)'; end
else
    onName = 'on';
end
if strcmp(res.fitSource, 'rising side')
    fitName = 'step fit (rising side)';
else
    fitName = 'step fit (whole sweep)';
end

figName = strtrim(['onOffDelta ' res.opts.Label]);
if strcmpi(res.opts.WindowStyle, 'docked')
    figure('Name', figName, 'Color', 'w', 'WindowStyle', 'docked');   % tab in the Figures window
else
    figure('Name', figName, 'Color', 'w', 'WindowStyle', 'normal', 'Position', [80 80 1150 820]);
end

% (a) IQ plane
subplot(2, 2, 1); hold on; box on; grid on;
h1 = plot(X(isMid) * sc, Y(isMid) * sc, 'o', 'Color', cMid);
h2 = plot(X(isOff) * sc, Y(isOff) * sc, 'o', 'Color', cOff, 'MarkerFaceColor', cOff, 'MarkerSize', 5);
h3 = plot(X(isOn)  * sc, Y(isOn)  * sc, 'o', 'Color', cOn,  'MarkerFaceColor', cOn,  'MarkerSize', 5);
h4 = plot(Xf * sc, Yf * sc, 'k-', 'LineWidth', 1);
h5 = quiver(muOff(1) * sc, muOff(2) * sc, res.delta(1) * sc, res.delta(2) * sc, 0, ...
    'k', 'LineWidth', 2, 'MaxHeadSize', 0.4);
axis equal;
xlabel('X (\muV_{rms})'); ylabel('Y (\muV_{rms})');
safeLegend({h1, h2, h3, h4, h5}, {'other', offName, onName, fitName, '\Delta (off\rightarrowon)'});
title(sprintf('IQ plane:  |\\DeltaV| = %.3f \\pm %.3f \\muV_{rms}', ...
    res.dV_rms * sc, res.dV_rms_err * sc));

% (b) X and Y vs V with step fit
subplot(2, 2, 2); hold on; box on; grid on;
h1 = plot(V, X * sc, 'o', 'Color', cX);
h2 = plot(Vf, Xf * sc, '-', 'Color', cX, 'LineWidth', 1.2);
h3 = plot(V, Y * sc, 's', 'Color', cY);
h4 = plot(Vf, Yf * sc, '-', 'Color', cY, 'LineWidth', 1.2);
xline(fit.V0, 'k--', 'V_0');
if isfinite(res.Vpeak), xline(res.Vpeak, ':', 'V_{max}', 'Color', cOn, 'LineWidth', 1.2); end
if isfinite(res.Vmin),  xline(res.Vmin,  ':', 'V_{min}', 'Color', cOff, 'LineWidth', 1.2); end
xlabel('Gate voltage (V)'); ylabel('Signal (\muV_{rms})');
safeLegend({h1, h2, h3, h4}, {'X', 'X fit', 'Y', 'Y fit'});
title(sprintf('%s:  V_0 = %.3f V,  w = %.3f V,  |\\DeltaZ| = %.3f \\muV_{rms}', ...
    fitName, fit.V0, fit.w, fit.dZ * sc));

% (c) projection onto separation axis
subplot(2, 2, 3); hold on; box on; grid on;
h1 = plot(V(isMid), p(isMid) * sc, 'o', 'Color', cMid);
h2 = plot(V(isOff), p(isOff) * sc, 'o', 'Color', cOff, 'MarkerFaceColor', cOff, 'MarkerSize', 5);
h3 = plot(V(isOn),  p(isOn)  * sc, 'o', 'Color', cOn,  'MarkerFaceColor', cOn,  'MarkerSize', 5);
h4 = plot(Vf, pf * sc, 'k-', 'LineWidth', 1);
h5 = plot(V, res.pSmooth * sc, '-', 'Color', [0.55 0.55 0.55], 'LineWidth', 1);
yline(0, ':', '\mu_{off}', 'Color', cOff, 'LineWidth', 1.5);
yline(res.dV_rms * sc, ':', '\mu_{on}', 'Color', cOn, 'LineWidth', 1.5);
xlabel('Gate voltage (V)'); ylabel('Projected signal p (\muV_{rms})');
safeLegend({h1, h2, h3, h4, h5}, {'other', offName, onName, fitName, 'smoothed'});
if isfinite(res.turn.drop)
    turnStr = sprintf(',  turn-back %.1f\\sigma', res.turn.sigma);
else
    turnStr = '';
end
title(sprintf('Projection on u (\\phi = %.1f^\\circ),  mode: %s%s', ...
    res.phi_deg, res.onMode, turnStr));

% (d) perpendicular (noise-only) channel
subplot(2, 2, 4); hold on; box on; grid on;
plot(V(isMid), q(isMid) * sc, 'o', 'Color', cMid);
plot(V(isOff), q(isOff) * sc, 'o', 'Color', cOff, 'MarkerFaceColor', cOff, 'MarkerSize', 5);
plot(V(isOn),  q(isOn)  * sc, 'o', 'Color', cOn,  'MarkerFaceColor', cOn,  'MarkerSize', 5);
plot(Vf, qf * sc, 'k-', 'LineWidth', 1);
yline(0, 'k:');
xlabel('Gate voltage (V)'); ylabel('Perpendicular q (\muV_{rms})');
title(sprintf('Perpendicular component,  SNR = %.2f', res.snr));

texLabel = strrep(res.opts.Label, '_', '\_');
sgtitle(sprintf('%s   on/off change = %.3f \\pm %.3f \\muV_{rms}  (%s)', ...
    texLabel, res.dV_rms * sc, res.dV_rms_err * sc, res.onMode));
end

% -------------------------------------------------------------------------
function safeLegend(h, names)
% Legend that skips series with no data: plot([], []) returns no object,
% which would otherwise leave more names than objects.
keep = ~cellfun(@isempty, h);
legend([h{keep}], names(keep), 'Location', 'best');
end
