classdef SIM900
    % SIM900  Driver for an SRS SIM900 mainframe hosting SIM928 isolated voltage sources.
    %
    % Changes w.r.t. the original version:
    %   1. rampSIM900Voltage: replaced undefined delay() with pause(); the ramp
    %      path is built with linspace so the final setpoint is ALWAYS reached
    %      exactly (the colon operator silently stops short when
    %      |V_target - V_now| is not an integer multiple of delta).
    %   2. All setpoints are written with sprintf('%.3f') to match the SIM928
    %      1 mV resolution (num2str uses ~5 significant digits, which is
    %      range-dependent).
    %   3. Hard +/-20 V range check and NaN check on the read-back setpoint.

    properties (Constant)
        V_RES = 1e-3;   % SIM928 setpoint resolution [V]
        V_MAX = 20;     % SIM928 output magnitude limit [V]
    end

    properties
        comPort
        client
        identifier
    end

    methods
        function SIM900 = SIM900(comPort)
            SIM900.client = serial_Connect(comPort);
            pause(1); % pause for connection to be established
            SIM900.comPort = comPort;
            SIM900.identifier = query(SIM900.client,"*IDN?");
        end

        function [] = setBuffer(SIM900,bufferSize)
            fclose(SIM900.client);
            SIM900.client.InputBufferSize  = bufferSize; % 512 per module
            SIM900.client.OutputBufferSize = bufferSize; % 512 per module
            fopen(SIM900.client);
        end

        function [] = setSIM900Voltage(SIM900,port,voltage)
            % Step (no ramp) the SIM928 in 'port' to 'voltage' [V].
            SIM900.checkRange(voltage);
            connectSIM900Port(SIM900,port);
            pause(0.1)
            fprintf(SIM900.client, sprintf('VOLT %.3f', voltage));
            disconnectSIM900Port(SIM900);
        end

        function [] = setBulkSIM900Voltage(SIM900,ports,voltages)
            for k = 1:numel(ports)
                setSIM900Voltage(SIM900,ports(k),voltages(k))
            end
        end

        function [] = rampSIM900Voltage(SIM900,port,voltage,pauser,delta)
            % Ramp the SIM928 in 'port' from its present setpoint to 'voltage' [V]
            % in increments no larger than |delta| [V], waiting 'pauser' [s]
            % after each increment. The endpoint is hit exactly.
            SIM900.checkRange(voltage);
            currentVoltage = str2double(querySIM900Voltage(SIM900, port));
            if isnan(currentVoltage)
                error('SIM900:readback', ...
                      'Could not read back setpoint of slot %d; ramp aborted.', port);
            end
            nSteps = max(1, ceil(abs(voltage - currentVoltage)/abs(delta)));
            % Quantise the path to the 1 mV DAC grid; drop the starting value
            vPath = round(linspace(currentVoltage, voltage, nSteps+1)/SIM900.V_RES)*SIM900.V_RES;
            vPath = vPath(2:end);

            connectSIM900Port(SIM900,port);
            for v = vPath
                fprintf(SIM900.client, sprintf('VOLT %.3f', v));
                while str2double(query(SIM900.client,'*OPC?')) == 0
                    % *OPC? returns 1 once the setpoint change has completed
                end
                pause(pauser)
            end
            disconnectSIM900Port(SIM900);
        end

        function [] = rampBulkSIM900Voltage(SIM900,ports,voltages)
            for k = 1:numel(ports)
                rampSIM900Voltage(SIM900,ports(k),voltages(k), 0.001, 0.001)
            end
        end

        function [voltage] = querySIM900Voltage(SIM900,port)
            connectSIM900Port(SIM900,port);
            voltage = query(SIM900.client,'VOLT?');
            disconnectSIM900Port(SIM900);
        end

        function [] = connectSIM900Port(SIM900,port)
            fprintf(SIM900.client, ['CONN ' num2str(port) ',"XYZ"']);
        end

        function [] = disconnectSIM900Port(SIM900)
            sendCommand(SIM900.client,'XYZ');   % escape string defined in CONN
        end

        function [] = setOutputSIM900Port(SIM900,port,onOff)
            % Turn port output on ('ON') or off ('OFF')
            connectSIM900Port(SIM900,port)
            if strcmp(onOff,'ON')
                fprintf(SIM900.client,'OPON');
            elseif strcmp(onOff,'OFF')
                fprintf(SIM900.client,'OPOF');
            end
            disconnectSIM900Port(SIM900)
        end
        function state = querySIM900Battery(SIM900, port)
            % Query battery state of the SIM928 in 'port'.
            %   state.code   : [a b] numeric codes for batteries A and B
            %                  1 = ON (driving output), 2 = CHARGE, 3 = READY (standby)
            %   state.A/.B   : string labels of the above
            %   state.service: true if the 'service batteries' indicator is lit
            connectSIM900Port(SIM900, port);
            raw = query(SIM900.client, 'BATS?');
            disconnectSIM900Port(SIM900);

            v = sscanf(raw, '%d,%d,%d');
            if numel(v) ~= 3 || any(v(1:2) < 1 | v(1:2) > 3)
                error('SIM900:battery', ...
                      'Unparseable BATS? reply from slot %d: "%s"', port, strtrim(raw));
            end
            labels        = ["ON", "CHARGE", "READY"];
            state.code    = v(1:2).';
            state.A       = labels(v(1));
            state.B       = labels(v(2));
            state.service = logical(v(3));
        end

        function switched = overrideSIM900Battery(SIM900, port, waitTime)
            % Force the SIM928 in 'port' to switch in its standby (READY) battery.
            % Returns true if the OVSR 'Battery Switch' flag (bit 2) confirms it.
            % waitTime [s]: settle time before verification (manual: >= 1 s).
            if nargin < 3, waitTime = 2; end
            BATTERY_SWITCH_BIT = 2;          % OVSR bit index (0-based)
            READY = 3;

            st = querySIM900Battery(SIM900, port);
            if ~any(st.code == READY)
                warning('SIM900:batteryNotReady', ...
                        ['Slot %d: no battery in READY state (A=%s, B=%s); ' ...
                         'BCOR would be ignored. Not issued.'], port, st.A, st.B);
                switched = false;
                return
            end

            connectSIM900Port(SIM900, port);
            query(SIM900.client, 'OVSR?');            % read-to-clear latched flags
            fprintf(SIM900.client, 'BCOR');
            pause(waitTime);                          % allow internal sync (<= 1 s)
            ovsr = str2double(query(SIM900.client, 'OVSR?'));
            disconnectSIM900Port(SIM900);

            switched = ~isnan(ovsr) && ...
                       logical(bitget(uint16(ovsr), BATTERY_SWITCH_BIT + 1)); % bitget is 1-based
            if ~switched
                warning('SIM900:batteryOverride', ...
                        'Slot %d: BCOR sent but no Battery Switch flag (OVSR = %g).', port, ovsr);
            end
        end

        function switched = overrideBulkSIM900Battery(SIM900, ports)
            switched = false(size(ports));
            for k = 1:numel(ports)
                switched(k) = overrideSIM900Battery(SIM900, ports(k));
            end
        end

    end
    

    methods (Access = private)
        function checkRange(SIM900, voltage)
            if ~isscalar(voltage) || ~isfinite(voltage) || abs(voltage) > SIM900.V_MAX
                error('SIM900:range', 'Setpoint %g V outside +/-%g V.', voltage, SIM900.V_MAX);
            end
        end
    end
end