function [hat, info] = dense(code, L, cfg, T)
%DENSE Full 64-entry message-passing decoder (flooding), one frame.
%   code : struct with N, M, chkVar{c}, chkCoef{c}
%   L    : 64xN channel costs, finite, lower = more likely
%   cfg  : struct with maxIter
%   T    : tables from nbldpc.gf.tables
%   hat  : 1xN decided symbols (0..63)
%   info : iters, ok (true if syndrome is zero), synd (Mx1)

% Initially every variable-to-check message is the channel cost
Q = cell(code.M,1);
R = cell(code.M,1);
for c = 1:code.M
    Q{c} = L(:, code.chkVar{c});
end

for iter = 1:cfg.maxIter
    % Check-node update
    for c = 1:code.M
        R{c} = nbldpc.decoder.checkNode(Q{c}, code.chkCoef{c}, T);
    end

    % Total cost and hard decision for each variable
    total = L;
    for c = 1:code.M
        v = code.chkVar{c};
        total(:,v) = total(:,v) + R{c};
    end
    [~, idx] = min(total, [], 1);     % ties go to the smaller symbol
    hat = idx - 1;

    % Syndrome check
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

    % Variable-to-check: leave out the target check's own message
    for c = 1:code.M
        v = code.chkVar{c};
        for k = 1:numel(v)
            q = total(:,v(k)) - R{c}(:,k);
            Q{c}(:,k) = q - min(q);
        end
    end
end

info = struct('iters',iter, 'ok',all(synd == 0), 'synd',synd);
end
