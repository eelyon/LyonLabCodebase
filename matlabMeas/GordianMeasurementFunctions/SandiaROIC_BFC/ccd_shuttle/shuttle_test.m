% dac = ccdV.DAC;
% ccdV.park();
% ccdV.forward('Wait', false);  t0 = tic;
% while toc(t0) < 1
%     m = baselDAC.splitList(dac.rawQuery('ALL M?'));
%     s = cellfun(@(g) dac.rawQuery(['C AWG-' g ' S?']),  {'C','D','F'}, 'UniformOutput', false);
%     c = cellfun(@(g) dac.rawQuery(['C AWG-' g ' CD?']), {'C','D','F'}, 'UniformOutput', false);
%     fprintf('%6.3f s  S=%s  CD=%s  M(22:24)=%s\n', toc(t0), ...
%         strjoin(s, '/'), strjoin(c, '/'), strjoin(m(22:24), '/'));
% end
% ccdV.waitDone();

% ccdV.park();
% ccdV.forward('Wait', false);  t0 = tic;
% pause(76*ccdV.Period + 0.02);                   % nominal end + 20 ms margin
% dac.rawQuery('C AWG-CDF STOP');                 % group stop; no 200 ms pause
% while toc(t0) < 1
%     m = baselDAC.splitList(dac.rawQuery('ALL M?'));
%     fprintf('%6.3f s  CD=%s  M(22:24)=%s\n', toc(t0), ...
%         dac.rawQuery('C AWG-C CD?'), strjoin(m(22:24), '/'));
% end
% ccdV.invalidate();      % STOP was sent outside the class

% q  = pinout.phi_h1_1.device;  ch = pinout.phi_h1_1.port;
% QDACMeasureLatency(q);   % one round trip, and batched vs. separate writes
% profile on
% rampDACVolts(q, ch, +2, 10); rampDACVolts(q, ch, -2, 10);
% profile viewer           % time spent in scpiQuery / flushWrites / pause

% % close all                                   % open figures were redrawn inside readline during your profile
% c = qDAC.client;  flush(c, "input");  N = 50;
% tA = zeros(N,1);  tB = zeros(N,1);
% for k = 1:N                                 % A: plain readline, as now
%     t = tic;  writeline(c, "*STB?");  readline(c);  tA(k) = toc(t);
% end
% for k = 1:N                                 % B: busy-wait on the input buffer first
%     t = tic;  writeline(c, "*STB?");
%     while c.NumBytesAvailable == 0, end
%     readline(c);  tB(k) = toc(t);
% end
% fprintf('readline %.2f ms | busy-wait %.2f ms (medians)\n', 1e3*median(tA), 1e3*median(tB));

% ip = qDAC.IPAddress;  N = 50;  tJ = zeros(N,1);
% s = java.net.Socket(ip, 5025);  s.setTcpNoDelay(true);  s.setSoTimeout(2000);
% out = s.getOutputStream;  in = s.getInputStream;
% cmd = int8(['*STB?' 10]);
% for k = 1:N
%     t = tic;  out.write(cmd);  out.flush();
%     while in.read() ~= 10, end            % read until the LF that ends the reply
%     tJ(k) = toc(t);
% end
% s.close();
% fprintf('Java socket: %.2f ms (median)\n', 1e3*median(tJ));

% % rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,+2,10)
% for i = 1:2
% rampDACVolts(baselDAC,12,+1,5); % delay(50e-3)
% rampDACVolts(qDAC,18,-1,5)
% rampDACVolts(qDAC,19,+1,5)
% rampDACVolts(baselDAC,12,-1,5); % delay(50e-3)
% rampDACVolts(qDAC,18,+1,5)
% rampDACVolts(qDAC,19,-1,5)
% end

% ccdH1.park(); ccdH1.move(2);

% %% 1. Release MATLAB's Telnet session (clear alone is not enough if a
% %     pinout struct or ccdShuttle still holds the object)
% ip = baselDAC.comPort;            % e.g. '192.168.0.5'
% baselDACClose(baselDAC);          % closes the socket everywhere
% 
% %% 2. Java socket timing
% N = 50;
% s = java.net.Socket(ip, 23);  s.setTcpNoDelay(true);  s.setSoTimeout(2000);
% out = s.getOutputStream;  in = s.getInputStream;
% pause(0.5);  while in.available() > 0, in.read(); end     % discard any greeting
% 
% cmds = {'1 S?', 'ALL V?'};        % queries only: nothing is written to the outputs
% for c = 1:numel(cmds)
%     msg = int8([cmds{c} 13 10]);  % CR+LF
%     t = zeros(N, 1);
%     for k = 1:N
%         tk = tic;  out.write(msg);  out.flush();
%         while true                % read until the LF that ends the reply
%             b = in.read();
%             if b == 10 || b < 0, break; end
%         end
%         t(k) = toc(tk);
%     end
%     fprintf('%-8s Java socket: %.2f ms (median), %.2f ms (max)\n', cmds{c}, 1e3*median(t), 1e3*max(t));
% end
% s.close();
% 
% %% 3. Reconnect as usual afterwards
% baselDAC = baselDAC(ip, 24, 'baselDAC');
% % then re-run your pinout script: its entries still point to the closed object

vhigh = +1;
vlow = -3;
ccdV.VHigh = vhigh;
ccdV.VLow = vlow;

% rampDACVolts(pinout.phi_v_2.device,pinout.phi_v_2.port,vlow,10)
rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,vhigh,10)
rampDACVolts(pinout.d4.device,pinout.d4.port,vlow,10)
rampDACVolts(pinout.phi_v_2.device,pinout.phi_v_2.port,vhigh,10)
rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,vlow,10)

ccdV.park(); ccdV.move(-1);

rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,vhigh,10)
rampDACVolts(pinout.phi_v_2.device,pinout.phi_v_2.port,vlow,10)
rampDACVolts(pinout.d4.device,pinout.d4.port,vhigh,10)
rampDACVolts(pinout.phi_h1_3.device,pinout.phi_h1_3.port,vlow,10)