%% On/off signal change from a guard-gate sweep
% Change in lock-in signal (V_rms) between the 'off' and 'on' plateaus,
% measured along the on/off separation axis in the IQ plane.
%
% Needs on the path: onOffDelta.m, projectOnOff.m, loadSweepFig.m
% Toolboxes: none (fminsearch is core MATLAB). R2018b+ for xline/yline/sgtitle.

% clear; close all; clc;

%% ---- Data ---------------------------------------------------------------
dataDir = 'C:\Users\ee_lyonlab_j409\Documents\GitHub\LyonLabCodebase\matlabMeas\Data\12_08_26\';
figFile = fullfile(dataDir,'Guard1_1389.fig');  
[~, label] = fileparts(figFile);       % -> 'Guard1_1378', used in titles/printout

[V, X, Y] = loadSweepFig(figFile);     % V in V, X/Y in V_rms

% Straight from the measurement loop instead (no .fig):
%   V = sweepVoltages;  X = lockinX;  Y = lockinY;  label = 'Guard1_1378';

%% ---- Analysis -----------------------------------------------------------
res = onOffDelta(V, X, Y, ...
    'OnSide', 'high', ...    % 'on' = more positive gate voltage
    'OnMode', 'extremum', ... % 'extremum' | 'auto' | 'peak' | 'plateau'
    'SmoothWidth', 0.2, ...  % V, boxcar used to locate the min/max ('extremum')
    'WindowWidth', 0.4, ...  % V, raw points averaged around the min/max ('extremum')
    'K',      3, ...         % off-plateau margin, in units of the step width w
    'Label',  label);

fprintf('%s: change in signal = %.3f +- %.3f uV_rms (projected), %.3f +- %.3f uV_rms (step fit)\n', ...
    label, 1e6 * res.dV_rms, 1e6 * res.dV_rms_err, 1e6 * res.fit.dZ, 1e6 * res.fit.dZ_err);

hemt = 1;
if hemt == 1
    hemt_v1e = Vrms_1e(alpha,cin1,g1);
elseif hemt == 2
    hemt_v1e = Vrms_1e(alpha,cin2,g2);
else
    warning("Choose hemt 1 or 2")
end

fprintf('%s: Number of electrons = %.3f +- %.3f (projected), %.3f +- %.3f (step fit)\n', ...
    label, res.dV_rms/hemt_v1e, res.dV_rms_err/hemt_v1e, res.fit.dZ/hemt_v1e, res.fit.dZ_err/hemt_v1e);

function Vrms = Vrms_1e(alpha,cin,g)
    qe = 1.602e-19;
    Vrms = (qe*alpha*g)/(cin*2*sqrt(2));
end


% Manual override if the automatic choice is not what you want:
% res = onOffDelta(V, X, Y, 'Label', label, 'OffRange', [-2.4 -1.8], 'OnRange', [-0.6 -0.4]);

% Save the figure under the same name, e.g. Guard1_1378_onoff.png (R2020a+):
% exportgraphics(gcf, [label '_onoff.png'], 'Resolution', 300);

%% ---- Single-shot time traces (same method as the Python code) ------------
% pr = projectOnOff(x_on, y_on, x_off, y_off, 'Plot', true, 'Label', label);
% fprintf('dV = %.4f uV_rms, SNR = %.2f, F = %.2f %%\n', 1e6*pr.dV_rms, pr.snr, 100*pr.F_vis);
%
% To reuse the sweep's axis on the traces (avoids estimating u from noisy data):
% p_on  = x_on  * res.u(1) + y_on  * res.u(2);
% p_off = x_off * res.u(1) + y_off * res.u(2);
