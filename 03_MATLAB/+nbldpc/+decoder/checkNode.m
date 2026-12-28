function R = checkNode(Q, h, T)
%CHECKNODE Dense check-node update over GF(64), forward-backward.
%   Q : 64xd variable-to-check costs, one column per edge (d >= 2)
%   h : 1xd nonzero GF(64) coefficients of this check
%   T : tables from nbldpc.gf.tables
%   R : 64xd check-to-variable costs, each column with minimum 0
d = numel(h);

% Move each message into the y = h*x domain: costY(y) = costX(inv(h)*y)
Y = zeros(64,d);
for k = 1:d
    Y(:,k) = Q(T.mul(T.inv(h(k)+1)+1, :) + 1, k);
end

F = Y;                               % F(:,k) combines edges 1..k
for k = 2:d-1
    F(:,k) = nbldpc.decoder.elemStep(F(:,k-1), Y(:,k), T.xorIdx);
end
B = Y;                               % B(:,k) combines edges k..d
for k = d-1:-1:2
    B(:,k) = nbldpc.decoder.elemStep(B(:,k+1), Y(:,k), T.xorIdx);
end

R = zeros(64,d);
for k = 1:d
    if k == 1
        out = B(:,2);
    elseif k == d
        out = F(:,d-1);
    else
        out = nbldpc.decoder.elemStep(F(:,k-1), B(:,k+1), T.xorIdx);
    end
    out = out(T.mul(h(k)+1, :) + 1);  % back to the x domain
    R(:,k) = out - min(out);
end
end
