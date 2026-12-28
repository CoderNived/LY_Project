function tests = test_dense
tests = functiontests(localfunctions);
end

function setupOnce(tc)
root = fileparts(fileparts(mfilename('fullpath')));
tc.applyFixture(matlab.unittest.fixtures.PathFixture(root));
tc.TestData.T = nbldpc.gf.tables();
[tc.TestData.code, tc.TestData.cw] = toyCode(tc.TestData.T);
end

function testNoiseless(tc)
[code, cw, T] = deal(tc.TestData.code, tc.TestData.cw, tc.TestData.T);
L = costs(cw);
[hat, info] = nbldpc.decoder.dense(code, L, struct('maxIter',20), T);
verifyEqual(tc, hat, cw);
verifyTrue(tc, info.ok);
verifyEqual(tc, info.iters, 1);
end

function testCorrectsOneWrongSymbol(tc)
[code, cw, T] = deal(tc.TestData.code, tc.TestData.cw, tc.TestData.T);
L = costs(cw);
wrong = bitxor(cw(3), 21);
L(:,3) = 4;
L(wrong+1, 3) = 0;                    % channel prefers a wrong symbol
L(cw(3)+1, 3) = 1;
[hat, info] = nbldpc.decoder.dense(code, L, struct('maxIter',20), T);
verifyEqual(tc, hat, cw);
verifyTrue(tc, info.ok);
end

function L = costs(cw)
L = 4*ones(64, numel(cw));
for v = 1:numel(cw)
    L(cw(v)+1, v) = 0;
end
end

function [code, cw] = toyCode(T)
% (12,6) code over GF(64): variables 1-6 information, 7-12 parity
rng(3);
M = 6;
code = struct('N',12, 'M',M, 'chkVar',{cell(M,1)}, 'chkCoef',{cell(M,1)});
cw = zeros(1,12);
cw(1:6) = randi([0 63], 1, 6);
for c = 1:M
    v = [c, mod(c-3,6)+1];
    if c > 1
        v = [v, 6+c-1];
    end
    h = randi([1 63], 1, numel(v)+1);
    s = 0;
    for k = 1:numel(v)
        s = bitxor(s, T.mul(h(k)+1, cw(v(k))+1));
    end
    cw(6+c) = T.mul(T.inv(h(end)+1)+1, s+1);
    code.chkVar{c} = [v, 6+c];
    code.chkCoef{c} = h;
end
end
