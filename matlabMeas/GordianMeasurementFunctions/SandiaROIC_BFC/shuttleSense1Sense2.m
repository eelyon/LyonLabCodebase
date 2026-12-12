function [] = shuttleSense1Sense2(pinout,ccd,varargin)
% Shuttle electrons from sense 1 to sense 2
p = inputParser;
isnonneg = @(x) isnumeric(x) && isscalar(x) && (x > 0);
p.addParameter('numSteps', 10, isnonneg);
p.addParameter('vhigh', 2, @(x) isnumeric(x) && isscalar(x) && (x >= 0));
p.addParameter('vlow', -1, @(x) isnumeric(x) && isscalar(x) && (x <= 0));
p.parse(varargin{:});

numSteps = p.Results.numSteps; % rampDACVolts
vhigh = p.Results.vhigh; % holding voltage of ccd
vlow = p.Results.vlow; % closing voltage of ccd
ccd.VHigh = vhigh;
ccd.VLow = vlow;

rampDACVolts(pinout.d5.device,pinout.d5.port,vlow,numSteps)
rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,vhigh,numSteps)
rampDACVolts(pinout.twiddle1.device,pinout.twiddle1.port,vhigh,numSteps)
rampDACVolts(pinout.sense1_l.device,pinout.sense1_l.port,vlow,numSteps,20e-3)
rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,vlow,numSteps)
rampDACVolts(pinout.guard1_r.device,pinout.guard1_r.port,vhigh,numSteps)
rampDACVolts(pinout.sense1_r.device,pinout.sense1_r.port,vhigh,numSteps)
rampDACVolts(pinout.twiddle1.device,pinout.twiddle1.port,vlow,numSteps)
rampDACVolts(pinout.guard1_r.device,pinout.guard1_r.port,vlow,numSteps)
rampDACVolts(pinout.d6.device,pinout.d6.port,vhigh,numSteps)
rampDACVolts(pinout.sense1_r.device,pinout.sense1_r.port,vlow,numSteps)
rampDACVolts(pinout.d4.device,pinout.d4.port,vhigh,numSteps)
rampDACVolts(pinout.d6.device,pinout.d6.port,vlow,numSteps)
rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,vhigh,numSteps)
rampDACVolts(pinout.d4.device,pinout.d4.port,vlow,numSteps)
rampDACVolts(pinout.phi_h1_1.device,pinout.phi_h1_1.port,vhigh,numSteps)
rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,vlow,numSteps)
rampDACVolts(pinout.d4.device,pinout.d4.port,vhigh,numSteps)
rampDACVolts(pinout.phi_h1_1.device,pinout.phi_h1_1.port,vlow,numSteps)
rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,vhigh,numSteps)
rampDACVolts(pinout.d4.device,pinout.d4.port,vlow,numSteps)
rampDACVolts(pinout.phi_v_2.device,pinout.phi_v_2.port,vhigh,numSteps); delay(0.1)
rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,vlow,numSteps); delay(0.1)

% ccd.park(); ccd.move(5); % 76 pixels

for j = 1:5
    rampDACVolts(pinout.phi_v_3.device, pinout.phi_v_3.port, vhigh, numSteps)
    rampDACVolts(pinout.phi_v_2.device, pinout.phi_v_2.port, vlow, numSteps)
    rampDACVolts(pinout.phi_v_1.device, pinout.phi_v_1.port, vhigh, numSteps)
    rampDACVolts(pinout.phi_v_3.device, pinout.phi_v_3.port, vlow, numSteps)
    rampDACVolts(pinout.phi_v_2.device, pinout.phi_v_2.port, vhigh, numSteps)
    rampDACVolts(pinout.phi_v_1.device, pinout.phi_v_1.port, vlow, numSteps)
end

% rampDACVolts(pinout.d4.device,pinout.d4.port,vhigh,numSteps); delay(0.1)
% rampDACVolts(pinout.phi_v_2.device,pinout.phi_v_2.port,vlow,numSteps); delay(0.1)
% rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,vhigh,numSteps)
% rampDACVolts(pinout.d4.device,pinout.d4.port,vlow,numSteps)
% rampDACVolts(pinout.phi_h1_1.device,pinout.phi_h1_1.port,vhigh,numSteps)
% rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,vlow,numSteps)
% rampDACVolts(pinout.d4.device,pinout.d4.port,vhigh,numSteps)
% rampDACVolts(pinout.phi_h1_1.device,pinout.phi_h1_1.port,vlow,numSteps)
% rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,vhigh,numSteps)
% rampDACVolts(pinout.d4.device,pinout.d4.port,vlow,numSteps)
% rampDACVolts(pinout.d7.device,pinout.d7.port,vhigh,numSteps)
% rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,vlow,numSteps)
% rampDACVolts(pinout.sense2_l.device,pinout.sense2_l.port,vhigh,numSteps)
% rampDACVolts(pinout.guard2_l.device,pinout.guard2_l.port,vhigh,numSteps)
% rampDACVolts(pinout.twiddle2.device,pinout.twiddle2.port,vhigh,numSteps)
% rampDACVolts(pinout.d7.device,pinout.d7.port,vlow,numSteps)

% % Reset sense1 for measurement
% rampDACVolts(pinout.guard1_r.device,pinout.guard1_r.port,-1,numSteps)
% rampDACVolts(pinout.d5.device,pinout.d5.port,-1,numSteps)
% rampDACVolts(pinout.sense1_l.device,pinout.sense1_l.port,0,numSteps,20e-3)
% rampDACVolts(pinout.guard1_l.device,pinout.guard1_l.port,0,numSteps)
% rampDACVolts(pinout.twiddle1.device,pinout.twiddle1.port,0,numSteps)

% % Reset sense2 for measurement
% rampDACVolts(pinout.guard2_r.device,pinout.guard2_r.port,-1,numSteps)
% rampDACVolts(pinout.d7.device,pinout.d7.port,-1,numSteps)
% rampDACVolts(pinout.sense2_l.device,pinout.sense2_l.port,0,numSteps,20e-3)
% rampDACVolts(pinout.guard2_l.device,pinout.guard2_l.port,0,numSteps)
% rampDACVolts(pinout.twiddle2.device,pinout.twiddle2.port,0,numSteps)
end