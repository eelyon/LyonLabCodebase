% Per-step transfer time and plateau length, baselDAC CH 12
tau = 4e-3;  N = 200;                                    % [s], steps
sUp = baselDACRampVoltage(dac, 12, 1, N, tau);
sDn = baselDACRampVoltage(dac, 12, 0, N, tau);

figure('Color', 'w');
tl = tiledlayout(2, 2, 'TileSpacing', 'compact');
runs = {sUp, sDn};  names = {'0 \rightarrow 1 V', '1 \rightarrow 0 V'};
for r = 1:2
    S = runs{r};
    nexttile(r);                                         % transfer time per step
    semilogy(S.tXfer * 1e3, '.'); hold on
    yline(tau * 1e3, 'r--', 'dwell');
    plot(S.lateSteps, S.tXfer(S.lateSteps) * 1e3, 'ro');
    grid on; xlabel('Step'); ylabel('T_{rt} [ms]'); title(names{r});

    nexttile(r + 2);                                     % plateau = send-to-send period
    P = S.period * 1e3;
    plot(2:N, P, '.'); hold on; yline(tau * 1e3, 'r--');
    grid on; xlabel('Step'); ylabel('Plateau [ms]');
    title(sprintf('mean %.3f ms, median %.3f ms, max %.3f ms', mean(P), median(P), max(P)));
end
title(tl, sprintf('Requested dwell %.3g ms', tau * 1e3));