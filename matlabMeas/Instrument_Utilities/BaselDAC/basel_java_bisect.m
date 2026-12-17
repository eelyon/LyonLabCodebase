% basel_java_bisect.m  - which part of the Java read path loses the reply?
ip = '172.29.117.62';
if exist('baselDAC', 'var') && isa(baselDAC, 'baselDAC'), baselDACClose(baselDAC); end
names = {'raw stream:     ALL M?', 'raw stream:     IDN?, ALL M?', ...
         'BufferedReader: ALL M?', 'BufferedReader: IDN?, ALL M? (as driver)'};
for v = 1:4
    s = java.net.Socket();
    s.connect(java.net.InetSocketAddress(ip, 23), int32(3000));
    s.setTcpNoDelay(true);  s.setSoTimeout(int32(5000));
    in  = s.getInputStream();  out = s.getOutputStream();
    rdr = java.io.BufferedReader(java.io.InputStreamReader(in, 'ISO-8859-1'));
    useRdr = v >= 3;
    try
        pause(0.5);  drainInput(in, rdr, useRdr);           % Telnet greeting
        r1 = '';
        if v == 2 || v == 4
            sendLine(out, 'IDN?');
            r1 = readQuiet(in, rdr, useRdr);
            drainInput(in, rdr, useRdr);
        end
        sendLine(out, 'ALL M?');
        if useRdr
            L = rdr.readLine();
            r2 = sprintf('class %s: %s', class(L), char(L));
        else
            r2 = readRawLine(in);
        end
        fprintf('%-42s | IDN ends with bytes [%s] | ALL M? -> %s\n', names{v}, ...
            num2str(double(r1(max(1, end-3):end))), r2(1:min(end, 60)));
    catch ME
        fprintf('%-42s | ERROR: %s\n', names{v}, ME.message);
    end
    s.close();  pause(1);
end

function sendLine(out, cmd)
    out.write(int8([double(cmd) 13 10]));  out.flush();
end
function drainInput(in, rdr, useRdr)
    if useRdr, while rdr.ready(), rdr.read(); end
    else,      while in.available() > 0, in.read(); end
    end
end
function txt = readQuiet(in, rdr, useRdr)            % as the driver reads IDN?
    txt = '';  t0 = tic;  tLast = tic;
    while toc(t0) < 5
        if useRdr, avail = rdr.ready(); else, avail = in.available() > 0; end
        if avail
            if useRdr, c = rdr.read(); else, c = in.read(); end
            if c < 0, txt = [txt '<EOF>']; return; end  %#ok<AGROW>
            txt(end+1) = char(c);  tLast = tic;         %#ok<AGROW>
        elseif ~isempty(txt) && toc(tLast) > 0.15
            return
        else
            pause(0.005);
        end
    end
end
function txt = readRawLine(in)
    txt = '';
    while true
        c = in.read();
        if c < 0, txt = [txt '<EOF>']; return; end      %#ok<AGROW>
        if c == 10, return; end
        if c ~= 13, txt(end+1) = char(c); end           %#ok<AGROW>
    end
end