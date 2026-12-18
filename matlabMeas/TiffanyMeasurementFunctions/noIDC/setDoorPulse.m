%% set up a door pulse using 2 channel AWG
% Ch 1 -> DoorE, Ch 2 -> DoorC

AwgDevice = AwgDoor;

% initialize
for i = 1:1:2
    set33622AFunctionType(AwgDevice,i,'PULS');
    set33622AOutputLoad(AwgDevice,i,'INF');   
    set33622ATriggerSource(AwgDevice,i,'BUS');
    set33622ABurstStateOn(AwgDevice,i,1);
    set33622ABurstNCycles(AwgDevice,i,1);
    set33622ABurstMode(AwgDevice,i,'TRIG');
end

% set door voltage parameters
set33622ADoorVoltageLowAndHigh(AwgDevice,1,-1,0)
set33622ADoorVoltageLowAndHigh(AwgDevice,2,2.5,3.5)

% set pulse width
Tau1 = 100e-6;
Tau2 = 75e-6;
set33622APulseWidth(AwgDevice, 1, Tau1);
set33622APulseWidth(AwgDevice, 2, Tau2);

% send trigger
set33622AOutput(AwgDevice,1,1);
set33622AOutput(AwgDevice,2,1);

send33622ATriggerBUS(AwgDevice)

% %% thin film door pulse
% % set door voltage parameters
% set33220InvertOutput(AwgTwiddle,1);           % invert the output so high is the default state
% 
% set33220VoltageHighAndLow(AwgTwiddle,-3,2)    % TfC gate
% set33220VoltageHighAndLow(AwgComp,-1,0.3)     % DoorEOut gate




