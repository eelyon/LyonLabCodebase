%% diagnoseSIM928Batteries.m
% Reads the battery-pack EEPROM of every SIM928 in the listed SIM900 slots
% and classifies why the 'service batteries' indicator is (still) lit.
%
% Indicator logic (SIM928 manual): the front-panel yellow 'service batteries'
% LED is set by the module controller from the pack EEPROM, i.e. when the
% charge-cycle count (BIDN? CYCLES) reaches the pack's design life
% (BIDN? MAXCY, ~1000 cycles). There is no remote command that clears it.

comPort = "COM3";     % <-- set to your SIM900 serial port
slots   = [1 2 3];    % <-- SIM900 slots populated with SIM928s

sim = SIM900(comPort);

ids = cell(numel(slots),1);
for k = 1:numel(slots)
    ids{k} = sim.querySIM900BatteryID(slots(k));
end
ids = [ids{:}];

% ---- Tabulate -----------------------------------------------------------
T = struct2table(ids);
T = T(:, {'port','PNUM','SERIAL','PDATE','CYCLES','MAXCY','lifeUsed','service'});
disp(T)

% ---- Diagnose ----------------------------------------------------------
for k = 1:numel(ids)
    b = ids(k);
    if ~b.service
        fprintf('Slot %d: indicator clear (%d/%d cycles).\n', b.port, b.CYCLES, b.MAXCY);
    elseif b.CYCLES < b.MAXCY
        fprintf(['Slot %d: EEPROM reports a fresh pack (%d/%d cycles) but flag is set.\n' ...
                 '         -> module has not re-read the pack: power-cycle the SIM900.\n'], ...
                 b.port, b.CYCLES, b.MAXCY);
    else
        fprintf(['Slot %d: EEPROM still reports %d/%d cycles (S/N %s, made %s).\n' ...
                 '         -> controller is reading an end-of-life pack ID. If only the\n' ...
                 '            cells were replaced, the old EEPROM/counter came with it.\n'], ...
                 b.port, b.CYCLES, b.MAXCY, b.SERIAL, b.PDATE);
    end
end

% ---- Plot: consumed fraction of rated cycle life per slot --------------
figure('Name','SIM928 battery life');
bh = bar(categorical("Slot " + string([ids.port])), 100*[ids.lifeUsed], 'FaceColor','flat');
bh.CData = repmat([0.20 0.45 0.75], numel(ids), 1);
bh.CData([ids.service], :) = repmat([0.85 0.55 0.10], nnz([ids.service]), 1);
yline(100, '--k', 'Rated design life (MAXCY)', 'LabelHorizontalAlignment','left');
ylabel('Charge cycles used / MAXCY  [%]');
title('SIM928 battery-pack cycle life (orange = service flag set)');
grid on
