function [V, X, Y] = loadSweepFig(figFile, xTitle, yTitle)
%LOADSWEEPFIG  Pull gate voltage, X and Y out of a saved sweep figure.
%
%   [V, X, Y] = loadSweepFig('Guard1_1378.fig')
%   [V, X, Y] = loadSweepFig(file, 'X vs Voltage', 'Y vs Voltage')
%
%   Finds the axes whose titles match xTitle / yTitle (case-insensitive) and
%   returns the XData/YData of the data series with the most points in each.

if nargin < 2 || isempty(xTitle), xTitle = 'X vs Voltage'; end
if nargin < 3 || isempty(yTitle), yTitle = 'Y vs Voltage'; end

fig = openfig(figFile, 'invisible');
cleanup = onCleanup(@() close(fig));
ax = findall(fig, 'Type', 'axes');

[V,  X] = axesData(ax, xTitle);
[Vy, Y] = axesData(ax, yTitle);

if numel(V) ~= numel(Vy) || any(abs(V - Vy) > 1e-9 * max(1, max(abs(V))))
    error('loadSweepFig: X and Y panels have different voltage axes.');
end
end

% -------------------------------------------------------------------------
function [xd, yd] = axesData(ax, titleStr)
titles = cell(numel(ax), 1);
for k = 1:numel(ax)
    t = ax(k).Title.String;
    if iscell(t), t = strjoin(t, ' '); end
    titles{k} = strtrim(char(t));
end
k = find(strcmpi(titles, titleStr), 1);
if isempty(k)
    error('loadSweepFig: no axes titled "%s". Found: %s', titleStr, strjoin(titles, ' | '));
end
h = findall(ax(k), '-property', 'YData');
h = h(arrayfun(@(o) isnumeric(o.YData) && numel(o.YData) > 1, h));
if isempty(h), error('loadSweepFig: axes "%s" holds no data series.', titleStr); end
[~, j] = max(arrayfun(@(o) numel(o.YData), h));
xd = double(h(j).XData(:));
yd = double(h(j).YData(:));
end
