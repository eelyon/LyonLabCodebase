function [] = unloadSense1(pinout,ccd,varargin)
% Move electrons from sense 1 back to Sommer-Tanner
p = inputParser;
isnonneg = @(x) isnumeric(x) && isscalar(x) && (x > 0);
p.addParameter('numSteps', 10, isnonneg);
p.addParameter('vhigh', 2, isnonneg);
p.addParameter('vlow', -1, @(x) isnumeric(x) && isscalar(x) && (x < 0));
p.parse(varargin{:});

numSteps = p.Results.numSteps; % rampDACVolts
vhigh = p.Results.vhigh; % holding voltage of ccd
vlow = p.Results.vlow; % closing voltage of ccd
ccd.VHigh = vhigh;
ccd.VLow = vlow;

rampDACVolts(pinout.guard1_r.device,pinout.guard1_r.port,vlow,numSteps)
rampDACVolts(pinout.sense1_l.device,pinout.sense1_l.port,vhigh,numSteps,20e-3)
rampDACVolts(pinout.twiddle1.device,pinout.twiddle1.port,vlow,numSteps)
rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,vlow,numSteps)
rampDACVolts(pinout.d5.device,pinout.d5.port,vhigh,numSteps) % open door
rampDACVolts(pinout.sense1_l.device,pinout.sense1_l.port,vlow,numSteps)
rampDACVolts(pinout.d4.device,pinout.d4.port,vhigh,numSteps) % open d4
rampDACVolts(pinout.d5.device,pinout.d5.port,vlow,numSteps) % close door
rampDACVolts(pinout.phi_h1_1.device,pinout.phi_h1_1.port,vhigh,numSteps) % open ccd1
rampDACVolts(pinout.d4.device,pinout.d4.port,vlow-1,numSteps) % close door

ccd.park(); ccd.move(-64);

% % Move electrons through horizontal CCD
% ccd_units = 64; % number of repeating units in ccd array
% for n = 1:ccd_units
%     rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,vhigh,numSteps) % open ccd3
%     rampDACVolts(pinout.phi_h1_1.device,pinout.phi_h1_1.port,vlow,numSteps) % close ccd1
%     rampDACVolts(pinout.phi_h1_2.device,pinout.phi_h1_2.port,vhigh,numSteps) % open ccd2
%     rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,vlow,numSteps) % close ccd3
%     rampDACVolts(pinout.phi_h1_1.device,pinout.phi_h1_1.port,vhigh,numSteps) % open ccd1
%     rampDACVolts(pinout.phi_h1_2.device,pinout.phi_h1_2.port,vlow,numSteps) % close ccd2
% end

% Dump electrons into Sommer-Tanner
rampDACVolts(pinout.d3.device,pinout.d3.port,vhigh,numSteps) % open 3rd door
rampDACVolts(pinout.phi_h1_1.device,pinout.phi_h1_1.port,vlow,numSteps) % close ccd1
rampDACVolts(pinout.d2.device,pinout.d2.port,vhigh,numSteps) % open 2nd door
rampDACVolts(pinout.d3.device,pinout.d3.port,vlow,numSteps) % close 3rd door
% rampDACVolts(pinout.d1_1.device,pinout.d1_1.port,vhigh,numSteps) % open 1st door
% rampDACVolts(pinout.d2.device,pinout.d2.port,vlow,numSteps) % close 2nd door
% rampDACVolts(pinout.d1_1.device,pinout.d1_1.port,vlow,numSteps) % close 1st door

% Reset Sense1
rampDACVolts(pinout.sense1_l.device,pinout.sense1_l.port,0,numSteps,20e-3)
rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,numSteps)
rampDACVolts(pinout.twiddle1.device,pinout.twiddle1.port,0,numSteps)
rampDACVolts(pinout.guard1_r.device,pinout.guard1_r.port,-2,numSteps)
rampDACVolts(pinout.d5.device,pinout.d5.port,-2,numSteps)

% % Move electrons back from cut off channels parallel to sense1
% rampDACVolts(pinout.phi_h1_1.device,pinout.phi_h1_1.port,vhigh,numSteps) % open ccd1
% rampDACVolts(pinout.d4.device,pinout.d4.port,vhigh,numSteps) % close door
% rampDACVolts(pinout.phi_h1_1.device,pinout.phi_h1_1.port,vlow,numSteps)
% rampDACVolts(pinout.d5.device,pinout.d5.port,vhigh,numSteps,pinout.d5.dwell) % open door
% rampDACVolts(pinout.d4.device,pinout.d4.port,vlow,numSteps) % close door
% rampDACVolts(pinout.d5.device,pinout.d5.port,-2,numSteps,pinout.d5.dwell)
end