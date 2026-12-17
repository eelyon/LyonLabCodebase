% Each channel: .port = SIM900 slot/port number, .bias = target voltage [V]
hemt = struct();
hemt.vg1.port = 2;  hemt.vg1.bias = 0.75;
hemt.vc1.port = 1;  hemt.vc1.bias = 1.9;
hemt.vf1.port = 3;  hemt.vf1.bias = 2.0;
hemt.vg2.port = 6;  hemt.vg2.bias = 0.75;
hemt.vc2.port = 7;  hemt.vc2.bias = 1.9;
hemt.vf2.port = 8;  hemt.vf2.bias = 2.0;

% Ramp parameters (passed straight through to rampSIM900Voltage)
rampStep  = 0.1;      % voltage step per increment [V]
rampDwell = 50e-3;    % dwell time per step [s]

% Explicit sequences (order matters for HEMT protection)
onOrder  = {'vf1','vc1','vg1', 'vf2','vc2','vg2'};
offOrder = {'vg1','vc1','vf1', 'vg2','vc2','vf2'};

on = 1;   % 1 = bias up, 0 = bias down

if on == 1
    % Enable sim900 outputs
    chanNames = fieldnames(hemt);           % all channels, creation order
    for k = 1:numel(chanNames)
        ch = hemt.(chanNames{k});           % dynamic field access -> struct
        setOutputSIM900Port(sim900, ch.port, 'ON');
    end
    confirmPrompt('Did you unground the hemt biases? (y/n) ');

    % Ramp biases
    for k = 1:numel(onOrder)
        ch = hemt.(onOrder{k});
        fprintf('Ramping %s (port %d) -> %.3f V\n', onOrder{k}, ch.port, ch.bias);
        rampSIM900Voltage(sim900, ch.port, ch.bias, rampStep, rampDwell);
    end
    confirmPrompt('Did you turn on the current sources? (y/n) ');
    disp('Good luck with your experiment!')
else
    % Ramp biases
    confirmPrompt('Did you turn off the current sources? (y/n) ');
    for k = 1:numel(offOrder)
        ch = hemt.(offOrder{k});
        fprintf('Ramping %s (port %d) -> 0 V\n', offOrder{k}, ch.port);
        rampSIM900Voltage(sim900, ch.port, 0, rampStep, rampDwell);
    end

    % Disable sim900 outputs
    confirmPrompt('Did you ground the hemt biases? (y/n) ');
    chanNames = fieldnames(hemt);           % all channels, creation order
    for k = 1:numel(chanNames)
        ch = hemt.(chanNames{k});           % dynamic field access -> struct
        setOutputSIM900Port(sim900, ch.port, 'OFF');
    end
    disp('Hope the experiment went well!')
end

function confirmPrompt(msg)
% Block until the user answers 'y' (case/whitespace tolerant)
    resp = '';
    while ~strcmpi(strtrim(resp), 'y')
        resp = input(msg, "s");
    end
end