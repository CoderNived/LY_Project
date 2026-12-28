function T = tables()
%TABLES GF(64) lookup tables for p(x) = 1 + x + x^6 (integer 67).
%   T.mul(a+1,b+1)    product a*b
%   T.inv(a+1)        inverse of a (entry for 0 is unused)
%   T.xorIdx(a+1,s+1) (a XOR s) + 1, used by the elementary step
alog = zeros(1,63);
x = 1;
for k = 1:63
    alog(k) = x;
    x = bitshift(x,1);
    if x >= 64
        x = bitxor(x,67);
    end
end
lg = zeros(1,64);
lg(alog+1) = 0:62;

[a,b] = ndgrid(1:63);
mul = zeros(64);
mul(2:64,2:64) = alog(mod(lg(a+1) + lg(b+1), 63) + 1);

invT = zeros(1,64);
invT(2:64) = alog(mod(-lg(2:64), 63) + 1);

[p,q] = ndgrid(0:63);
T = struct('mul',mul, 'inv',invT, 'xorIdx',bitxor(p,q)+1, 'alog',alog, 'log',lg);
end
