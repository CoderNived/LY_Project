function out = elemStep(A, B, xorIdx)
%ELEMSTEP Dense elementary step over GF(64), costs (lower = more likely).
%   out(s+1) = min over a of A(a+1) + B((a XOR s)+1)
%   A, B   : 64x1 cost vectors
%   xorIdx : 64x64 table from nbldpc.gf.tables
out = min(A(:) + B(xorIdx), [], 1).';
end
