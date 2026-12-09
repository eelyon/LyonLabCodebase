function plotBiasSweep3D(results)
% PLOTBIASSWEEP3D  Visualise the output of runBiasSweep3D.
%
%   plotBiasSweep3D(results)
%   plotBiasSweep3D('biasSweep3D_YYYYMMDD_HHMMSS.mat')
%
%   Figure 1: f3dB(Vd1, Vd2) heat maps, one tile per Vg (common colour scale).
%             'x' = censored (f3dB > stopfreq), white star = optimum.
%   Figure 2: G0(Vd1, Vd2) heat maps, same layout.
%   Figure 3: f3dB vs G0 for every bias point, coloured by Vg, Pareto front.
%   Figure 4: Bode magnitude/phase at the optimum and at the grid extremes.

if ischar(results) || isstring(results)
    S = load(results, 'results');  results = S.results;
end

Vg  = results.Vg_V;   Vd1 = results.Vd1_V;   Vd2 = results.Vd2_V;
nG  = numel(Vg);      nD1 = numel(Vd1);      nD2 = numel(Vd2);
bw_kHz = results.f3dB_Hz / 1e3;
hasBest = isfield(results, 'best') && ~isempty(results.best);

% ---------------- Fig 1 & 2: heat maps per Vg slice ----------------
maps   = {bw_kHz,                 results.G0};
labels = {'f_{-3dB} [kHz]',       'G_0 [V/V]'};
names  = {'Bandwidth map',        'Passband gain map'};
for m = 1:2
    Z    = maps{m};
    clim = [min(Z(:)), max(Z(:))];
    if ~all(isfinite(clim)) || clim(1) == clim(2), clim = 'auto'; end
    figure('Name', names{m}, 'Color', 'w');
    tl = tiledlayout('flow', 'TileSpacing', 'compact', 'Padding', 'compact');
    for iG = 1:nG
        nexttile;
        Zs = reshape(Z(iG, :, :), nD1, nD2);              % rows: Vd1, cols: Vd2
        imagesc(Vd2, Vd1, Zs, 'AlphaData', isfinite(Zs));
        set(gca, 'YDir', 'normal');  axis tight;  hold on
        if ~ischar(clim), caxis(clim); end
        [r, c] = find(reshape(results.censored(iG, :, :), nD1, nD2));
        plot(Vd2(c), Vd1(r), 'kx', 'MarkerSize', 8, 'LineWidth', 1.5);
        if hasBest && results.best.iG == iG
            plot(results.best.Vd2_V, results.best.Vd1_V, 'p', 'MarkerSize', 16, ...
                 'MarkerFaceColor', 'w', 'MarkerEdgeColor', 'k');
        end
        title(sprintf('V_g = %+.3f V', Vg(iG)));
        xlabel('V_{d2} [V]');  ylabel('V_{d1} [V]');
    end
    cb = colorbar;  cb.Layout.Tile = 'east';  cb.Label.String = labels{m};
    title(tl, names{m});
end

% ---------------- Fig 3: gain-bandwidth trade-off ----------------
VgGrid = repmat(Vg(:), 1, nD1, nD2);                      % Vg of every point
ok   = isfinite(results.G0(:)) & isfinite(bw_kHz(:));
G0v  = results.G0(ok);   bwv = bw_kHz(ok);   vgv = VgGrid(ok);

% Pareto front: no other point has both higher G0 and higher f3dB.
[G0s, o]  = sort(G0v, 'descend');
bws       = bwv(o);
runMax    = cummax([-Inf; bws(1:end-1)]);
isPareto  = bws > runMax;

figure('Name', 'Gain-bandwidth trade-off', 'Color', 'w');
scatter(G0v, bwv, 36, vgv, 'filled');  hold on;  grid on
plot(G0s(isPareto), bws(isPareto), 'k-o', 'LineWidth', 1.5, 'MarkerSize', 5);
if hasBest
    plot(results.best.G0, results.best.f3dB_Hz/1e3, 'rp', 'MarkerSize', 16, ...
         'MarkerFaceColor', 'r');
end
cb = colorbar;  cb.Label.String = 'V_g [V]';
xlabel('Passband gain G_0 [V/V]');  ylabel('f_{-3dB} [kHz]');
legTxt = {'bias points', 'Pareto front', 'selected optimum'};
legend(legTxt(1:2 + hasBest), 'Location', 'best');
title('Gain vs. bandwidth over the (V_g, V_{d1}, V_{d2}) grid');

% ---------------- Fig 4: Bode plots at optimum and grid corners ----------------
f = results.f_Hz;
sel = [1 1 1; nG nD1 nD2];                                % grid extremes
if hasBest, sel = [results.best.iG results.best.iD1 results.best.iD2; sel]; end
sel = unique(sel, 'rows', 'stable');

figure('Name', 'Bode plots', 'Color', 'w');
ax1 = subplot(2, 1, 1);  hold on;  grid on;  set(ax1, 'XScale', 'log');
ax2 = subplot(2, 1, 2);  hold on;  grid on;  set(ax2, 'XScale', 'log');
leg = cell(1, size(sel, 1));
for k = 1:size(sel, 1)
    i = num2cell(sel(k, :));
    G   = squeeze(results.Gmag(i{:}, :)).';
    phi = squeeze(results.phase_rad(i{:}, :)).';
    lw  = 1 + (k == 1 && hasBest);
    semilogx(ax1, f, 20*log10(G), 'LineWidth', lw);
    semilogx(ax2, f, unwrap(phi)*180/pi, 'LineWidth', lw);
    leg{k} = sprintf('V_g=%+.2f, V_{d1}=%.2f, V_{d2}=%.2f', ...
                     Vg(sel(k,1)), Vd1(sel(k,2)), Vd2(sel(k,3)));
end
ylabel(ax1, '|G| [dB re 1 V/V]');  legend(ax1, leg, 'Location', 'southwest');
ylabel(ax2, 'Phase [deg]');        xlabel(ax2, 'Frequency [Hz]');
linkaxes([ax1 ax2], 'x');  xlim(ax1, [min(f) max(f)]);
title(ax1, 'Transfer function: optimum (bold) and grid extremes');
end
