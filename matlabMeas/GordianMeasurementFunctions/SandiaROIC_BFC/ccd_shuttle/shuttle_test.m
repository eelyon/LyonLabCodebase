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

ccdV.park();
ccdV.forward('Wait', false);  t0 = tic;
pause(76*ccdV.Period + 0.02);                   % nominal end + 20 ms margin
dac.rawQuery('C AWG-CDF STOP');                 % group stop; no 200 ms pause
while toc(t0) < 1
    m = baselDAC.splitList(dac.rawQuery('ALL M?'));
    fprintf('%6.3f s  CD=%s  M(22:24)=%s\n', toc(t0), ...
        dac.rawQuery('C AWG-C CD?'), strjoin(m(22:24), '/'));
end
ccdV.invalidate();      % STOP was sent outside the class