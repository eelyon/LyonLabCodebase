function res = fitHEMTRolloff(src, varargin)
% FITHEMTROLLOFF  Fit the roll-off of a HEMT amplifier from an MFLI frequency sweep.
%
%   res = fitHEMTRolloff('MFLIFreqSweep_1099.fig')
%   res = fitHEMTRolloff(sample)     % sample = data.(device).demods(1).sample{1}
%   res = fitHEMTRolloff(..., 'Name', value)
%
% Options (name-value):
%   'Vin_pp'  drive amplitude [Vpp], only used to report gain   (default 2e-3)
%   'nPoles'  number of identical amplifier poles               (default 1)
%   'fRange'  [fmin fmax] in Hz, restricts the fitted points    (default [0 Inf])
%   'Rnode'   resistance from the gate node to AC ground [Ohm]  (default 0.5e6)
%             1 MOhm to the DAC || 1 MOhm behind the 1 nF; only used to
%             convert f_hp into the total gate-node capacitance Cc + Cp.
%
% Model (fitted to the amplitude, residuals in dB):
%   |H(f)| = A * (f/fhp)/sqrt(1 + (f/fhp)^2) * (1 + (f/fp)^2)^(-n/2)
%     fhp = 1/(2*pi*Rnode*(Cc + Cp))   coupling-capacitor high-pass at the gate node
%     fp  = amplifier pole(s); the -3 dB amplifier bandwidth is
%     fc  = fp*sqrt(2^(1/n) - 1)       (fc = fp for n = 1)
% The 1 nF / 1 MOhm high-pass (159 Hz) is far below the sweep and is ignored.
%
% The phase is not fitted. It is used as a model check: after subtracting
% the model phase, what remains should be a constant (about 180 deg for an
% inverting stage) plus a line in f (cable delay). Curvature in the phase
% residual means the pole count is wrong; try 'nPoles', 2.
%
% Output struct res: fc, fc_err, fhp, fhp_err, fp, A, gain, Ctot, delay,
% phase0, rms_dB, rms_deg, n, f, amp, phase. The errors are 1-sigma
% statistical errors; they assume uncorrelated residuals, so treat them as
% lower bounds.

p = inputParser;
p.addParameter('Vin_pp', 4e-3);
p.addParameter('nPoles', 1);
p.addParameter('fRange', [0 Inf]);
p.addParameter('Rnode', 0.5e6);
p.parse(varargin{:});
o = p.Results;
n = o.nPoles;

%% Data
[f, amp, phs] = loadSweep(src);
keep = isfinite(f) & isfinite(amp) & amp > 0 & f >= o.fRange(1) & f <= o.fRange(2);
[f, idx] = sort(f(keep));  amp = amp(keep);  amp = amp(idx);  phs = phs(keep);  phs = phs(idx);

%% Fit |H| in dB; parameters are q = [A, fhp, fp], fitted as log(q) to keep them positive
model = @(q, f) q(1) * (f/q(2)) ./ sqrt(1 + (f/q(2)).^2) .* (1 + (f/q(3)).^2).^(-n/2);
resid = @(lq) 20*log10(model(exp(lq), f) ./ amp);           % [dB]

[Apk, ipk] = max(amp);
fhp0 = f(1) * Apk / amp(1);                                  % below fhp, amp ~ A*f/fhp
i3   = find(amp(ipk:end) < Apk/sqrt(2), 1) + ipk - 1;        % first -3 dB point above peak
if isempty(i3), i3 = numel(f); end
fp0  = f(i3) / sqrt(2^(1/n) - 1);

opt = optimset('TolX', 1e-10, 'TolFun', 1e-12, 'MaxFunEvals', 1e4, 'MaxIter', 1e4);
lq  = fminsearch(@(lq) sum(resid(lq).^2), log([Apk, fhp0, fp0]), opt);
q   = exp(lq);

% 1-sigma errors from the Jacobian of the dB residuals (relative, since params are logs)
r = resid(lq);  J = zeros(numel(r), 3);  h = 1e-6;
for k = 1:3
    dq = zeros(1, 3);  dq(k) = h;
    J(:, k) = (resid(lq + dq) - resid(lq - dq)) / (2*h);
end
relErr = sqrt(diag(sum(r.^2)/(numel(r) - 3) * inv(J'*J)))';

res.n       = n;
res.A       = q(1);                                          % mid-band amplitude [Vpp]
res.gain    = q(1) / o.Vin_pp;                               % mid-band gain [V/V]
res.fhp     = q(2);   res.fhp_err = q(2)*relErr(2);
res.fp      = q(3);
res.fc      = q(3)*sqrt(2^(1/n) - 1);   res.fc_err = res.fc*relErr(3);
res.Ctot    = 1/(2*pi*o.Rnode*q(2));                         % Cc + Cp [F]
res.rms_dB  = sqrt(mean(r.^2));

%% Phase check: residual = phase0 - 360*f*delay
phiModel = 90 - atand(f/q(2)) - n*atand(f/q(3));             % [deg], no sign, no delay
res.delay = NaN;  res.phase0 = NaN;  res.rms_deg = NaN;
if any(isfinite(phs))
    dphi = unwrap((phs - phiModel)*pi/180) * 180/pi;
    c    = polyfit(f, dphi, 1);
    res.delay   = -c(1)/360;                                 % [s]
    res.phase0  = mod(c(2) + 180, 360) - 180;                % [deg]
    res.rms_deg = sqrt(mean((dphi - polyval(c, f)).^2));
end
res.f = f;  res.amp = amp;  res.phase = phs;

%% Report
fprintf('\nHEMT roll-off fit: %d pole(s), %d points, %.3g to %.3g Hz\n', n, numel(f), f(1), f(end));
fprintf('  f_c  (amplifier, -3 dB) = %8.2f +/- %.2f kHz\n', res.fc/1e3, res.fc_err/1e3);
fprintf('  f_hp (input coupling)   = %8.2f +/- %.2f kHz  ->  Cc + Cp = %.2f pF (Rnode = %.3g Ohm)\n', ...
        res.fhp/1e3, res.fhp_err/1e3, res.Ctot*1e12, o.Rnode);
fprintf('  mid-band gain           = %8.3f V/V (%.2f dB) for Vin = %.3g mVpp\n', ...
        res.gain, 20*log10(res.gain), o.Vin_pp*1e3);
fprintf('  RMS amplitude residual  = %8.3f dB\n', res.rms_dB);
if isfinite(res.delay)
    fprintf('  phase check: offset = %.1f deg, delay = %.1f ns, RMS residual = %.2f deg\n', ...
            res.phase0, res.delay*1e9, res.rms_deg);
end

%% Plot
ff   = logspace(log10(f(1)), log10(f(end)), 600)';
GdB  = @(x) 20*log10(x / o.Vin_pp);
figure('Name', 'HEMT roll-off fit', 'Color', 'w');

ax1 = subplot(3, 1, 1);
semilogx(f, GdB(amp), 'k.', ff, GdB(model(q, ff)), 'r-', 'LineWidth', 1.2); hold on
yl = ylim;
plot([res.fc res.fc], yl, 'b--', [res.fhp res.fhp], yl, 'm--');
plot(ff, GdB(q(1))*ones(size(ff)) - 3, ':', 'Color', [0.5 0.5 0.5]);
hold off; ylim(yl); grid on
ylabel('Gain [dB]')
legend('Measured', sprintf('Fit, n = %d', n), sprintf('f_c = %.1f kHz', res.fc/1e3), ...
       sprintf('f_{hp} = %.1f kHz', res.fhp/1e3), 'A - 3 dB', 'Location', 'best')

ax2 = subplot(3, 1, 2);
semilogx(f, r, 'k.-'); grid on
ylabel('Fit - data [dB]')

ax3 = subplot(3, 1, 3);
wrap = @(x) mod(x + 180, 360) - 180;
if isfinite(res.delay)
    phiFit = wrap(res.phase0 + 90 - atand(ff/q(2)) - n*atand(ff/q(3)) - 360*ff*res.delay);
    phiFit([false; abs(diff(phiFit)) > 180]) = NaN;          % break the line at +/-180 wraps
    semilogx(f, wrap(phs), 'k.', ff, phiFit, 'r-', 'LineWidth', 1.2);
    legend('Measured', sprintf('Model + %.0f ns delay', res.delay*1e9), 'Location', 'southwest')
end
grid on; ylim([-180 180]); set(gca, 'YTick', -180:90:180)
ylabel('Phase [deg]'); xlabel('Frequency [Hz]')
linkaxes([ax1 ax2 ax3], 'x'); xlim([f(1) f(end)])
end

%% ------------------------------------------------------------------------
function [f, amp, phs] = loadSweep(src)
% Returns frequency [Hz], amplitude [Vpp] and phase [deg] as column vectors.
if isstruct(src)                                    % ziDAQ sweeper sample
    f   = src.grid(:);
    amp = 2*sqrt(2) * src.r(:);                     % Vrms -> Vpp
    phs = src.phase(:) * 180/pi;
    return
end
fig = openfig(src, 'invisible');
cleanup = onCleanup(@() close(fig));
f = [];  amp = [];  phs = [];
for ax = findobj(fig, 'Type', 'axes')'
    lab = ax.YLabel.String;
    if iscell(lab), lab = strjoin(lab, ' '); end
    ln = findobj(ax, 'Type', 'line');
    if isempty(ln), continue; end
    [~, k] = max(arrayfun(@(h) numel(h.XData), ln));    % skip data-tip markers
    x = ln(k).XData(:);  y = ln(k).YData(:);
    if contains(lab, 'Phase', 'IgnoreCase', true)
        phs = y;
    elseif contains(lab, 'Amplitude', 'IgnoreCase', true) && ~contains(lab, 'max', 'IgnoreCase', true)
        f = x;  amp = y;                            % raw amplitude, not the normalized one
    end
end
if isempty(amp), error('No raw amplitude axes found in %s', src); end
if isempty(phs), phs = nan(size(f)); end
end
