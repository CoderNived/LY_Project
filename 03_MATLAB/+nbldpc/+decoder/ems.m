function [hat, info] = ems(code, L, cfg, T)
%EMS Extended Min-Sum decoder (flooding), one frame.
%   code, L, T : as for nbldpc.decoder.dense
%   cfg  : struct with maxIter, nm (1..64), offset (>= 0)
%   Each message keeps its nm cheapest (symbol, cost) pairs. Equal costs
%   are ordered by symbol value.

nm = cfg.nm;
QS = cell(code.M,1);  QC = cell(code.M,1);  R = cell(code.M,1);
for c = 1:code.M
    [QS{c}, QC{c}] = truncate(L(:, code.chkVar{c}), nm);
end

for iter = 1:cfg.maxIter
    for c = 1:code.M
        R{c} = checkUpdate(QS{c}, QC{c}, code.chkCoef{c}, T, cfg);
    end

    total = L;
    for c = 1:code.M
        v = code.chkVar{c};
        total(:,v) = total(:,v) + R{c};
    end
    [~, idx] = min(total, [], 1);
    hat = idx - 1;

    synd = zeros(code.M,1);
    for c = 1:code.M
        v = code.chkVar{c};
        h = code.chkCoef{c};
        for k = 1:numel(v)
            synd(c) = bitxor(synd(c), T.mul(h(k)+1, hat(v(k))+1));
        end
    end
    if all(synd == 0)
        break
    end

    for c = 1:code.M
        v = code.chkVar{c};
        [QS{c}, QC{c}] = truncate(total(:,v) - R{c}, nm);
    end
end

info = struct('iters',iter, 'ok',all(synd == 0), 'synd',synd);
end

function [S, C] = truncate(full, nm)
% Best nm entries of each column, normalized so the best costs 0.
% sort is stable, so ties keep symbol order.
[C, idx] = sort(full, 1);
S = idx(1:nm,:) - 1;
C = C(1:nm,:) - C(1,:);
end

function R = checkUpdate(S, C, h, T, cfg)
% Forward-backward on truncated lists; returns 64xd costs in the x domain.
d = numel(h);
for k = 1:d                                    % y = h*x
    row = T.mul(h(k)+1, :);
    S(:,k) = row(S(:,k)+1);
end

FS = S;  FC = C;
for k = 2:d-1
    [FS(:,k), FC(:,k)] = elemStepList(FS(:,k-1), FC(:,k-1), S(:,k), C(:,k), T, cfg.nm);
end
BS = S;  BC = C;
for k = d-1:-1:2
    [BS(:,k), BC(:,k)] = elemStepList(BS(:,k+1), BC(:,k+1), S(:,k), C(:,k), T, cfg.nm);
end

R = zeros(64,d);
for k = 1:d
    if k == 1
        s = BS(:,2);  c = BC(:,2);
    elseif k == d
        s = FS(:,d-1);  c = FC(:,d-1);
    else
        [s, c] = elemStepList(FS(:,k-1), FC(:,k-1), BS(:,k+1), BC(:,k+1), T, cfg.nm);
    end
    full = (c(end) + cfg.offset) * ones(64,1); % unlisted symbols
    full(s+1) = c;
    R(:,k) = full(T.mul(h(k)+1, :) + 1);       % back to x
end
end

function [s, c] = elemStepList(as, ac, bs, bc, T, nm)
% nm x nm candidates; a repeated symbol keeps its lowest cost.
cost = ac + bc.';
idx = T.xorIdx(as+1, bs+1);
[sorted, order] = sort(cost(:), 'descend');
full = inf(64,1);
full(idx(order)) = sorted;                     % last write is the smallest
[s, c] = truncate(full, nm);
end
