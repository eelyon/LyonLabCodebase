function [f3dB, G0, info] = extractBandwidth3dB(f, G, varargin)
% EXTRACTBANDWIDTH3DB  Upper -3 dB corner frequency of a low-pass-like response.
%
%   [f3dB, G0, info] = extractBandwidth3dB(f, G, 'Name', Value, ...)
%
%   f : frequency grid [Hz] (vector)
%   G : linear magnitude |H(f)| (V/V, or raw Vrms -- only ratios are used)
%
%   Name-value options
%     'RefMode' : 'lowfreq' (default) G0 = mean of the first NRef points;
%                 the search for the crossing starts at f(1).
%                 'peak'  G0 = max(G); the search starts at the peak. Use this
%                 if an input/output AC-coupling high-pass is visible in-band.
%     'NRef'    : number of low-frequency points averaged for G0 (default 5)
%     'DropdB'  : threshold below G0 [dB] (default 20*log10(sqrt(2)) = 3.0103)
%
%   Outputs
%     f3dB : corner frequency [Hz], linearly interpolated in (log10 f, dB).
%            NaN if the response never falls below threshold (see info.censored).
%     G0   : reference (passband) gain, same units as G
%     info : .censored   true  -> f3dB > f(end): extend 'stopfreq'
%            .peaking_dB 20*log10(max(G)/G0), > 0 indicates complex poles
%            .idx        index of the first sample below threshold

p = inputParser;
p.addParameter('RefMode', 'lowfreq', @(s) any(strcmpi(s, {'lowfreq','peak'})));
p.addParameter('NRef', 5, @(x) isnumeric(x) && isscalar(x) && x >= 1);
p.addParameter('DropdB', 20*log10(sqrt(2)), @(x) isnumeric(x) && isscalar(x) && x > 0);
p.parse(varargin{:});

info = struct('censored', false, 'peaking_dB', NaN, 'idx', NaN);
f3dB = NaN;  G0 = NaN;

% ---- Sanitise: column vectors, finite, positive f, sorted ascending ----
f = f(:);  G = abs(G(:));
valid = isfinite(f) & isfinite(G) & (f > 0) & (G > 0);
f = f(valid);  G = G(valid);
if numel(f) < 3, return; end
[f, order] = sort(f);  G = G(order);

% ---- Passband reference ----
switch lower(p.Results.RefMode)
    case 'lowfreq'
        nRef   = min(p.Results.NRef, numel(G));
        G0     = mean(G(1:nRef));
        iStart = 1;
    case 'peak'
        [G0, iStart] = max(G);
end

L_dB            = 20*log10(G ./ G0);          % normalised response [dB]
target_dB       = -p.Results.DropdB;
info.peaking_dB = 20*log10(max(G) / G0);

% ---- First crossing below threshold at or above the reference index ----
kRel = find(L_dB(iStart:end) < target_dB, 1, 'first');
if isempty(kRel)
    info.censored = true;                     % corner lies above f(end)
    return
end
k = iStart + kRel - 1;
if k == 1, return; end                        % below threshold at first point: ill-defined
info.idx = k;

% ---- Linear interpolation in (log10 f, dB) between samples k-1 and k ----
x = log10(f([k-1, k]));
y = L_dB([k-1, k]);
f3dB = 10^( x(1) + (target_dB - y(1)) * (x(2) - x(1)) / (y(2) - y(1)) );
end
