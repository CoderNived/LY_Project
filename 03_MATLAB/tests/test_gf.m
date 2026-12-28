function tests = test_gf
tests = functiontests(localfunctions);
end

function setupOnce(tc)
root = fileparts(fileparts(mfilename('fullpath')));
tc.applyFixture(matlab.unittest.fixtures.PathFixture(root));
end

function testMulMatchesToolbox(tc)
T = nbldpc.gf.tables();
[a,b] = ndgrid(0:63);
ref = gf(a,6,67) .* gf(b,6,67);
verifyEqual(tc, T.mul, double(ref.x));
end

function testInverse(tc)
T = nbldpc.gf.tables();
for a = 1:63
    verifyEqual(tc, T.mul(a+1, T.inv(a+1)+1), 1);
end
end

function testAlphaToSix(tc)
T = nbldpc.gf.tables();
verifyEqual(tc, T.alog(7), 3);   % alpha^6 = 1 + alpha
end
