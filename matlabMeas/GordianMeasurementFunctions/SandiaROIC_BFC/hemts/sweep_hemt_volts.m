% cfg.comPort = 'COM3';  cfg.mfliID = 'dev2061';
% cfg.slot    = struct('Vg', 6, 'Vd1', 7, 'Vd2', 8);
% cfg.Vg_V    = linspace(0.4, 0.8, 10);
% cfg.minGain_VV = 15;
% r = runBiasSweep3D(cfg);   plotBiasSweep3D(r);
% rVd2 = runBiasSweep3D(struct('Vg_V', 0.6, 'Vd1_V', 1.8, 'Vd2_V', 2.10:0.05:2.30));
% plotBiasSweep3D(rVd2);

% for vg = 0.5:0.05:0.8
    % setSIM900Voltage(sim900,6,vg)

% for vd1 = 1.6:0.05:1.9
    % setSIM900Voltage(sim900,7,vd1)

for vd2 = 1.9:0.05:2.3
    setSIM900Voltage(sim900,8,vd2)

    MFLIFreqSweep('dev32061','amplitude',2e-3,'startfreq',1e4,'stopfreq',2e6,'savedata',1);
end