function tests = test_checkNode
tests = functiontests(localfunctions);
end

function setupOnce(tc)
root = fileparts(fileparts(mfilename('fullpath')));
tc.applyFixture(matlab.unittest.fixtures.PathFixture(root));
tc.TestData.T = nbldpc.gf.tables();
end

function testDegree4MatchesBruteForce(tc)
T = tc.TestData.T;
rng(2);
h = [1 5 17 42];
Q = 10*rand(64,4);
R = nbldpc.decoder.checkNode(Q, h, T);

[a,b,c] = ndgrid(0:63);
x = {a, b, c};
for k = 1:4
    others = setdiff(1:4, k);
    cost = 0;
    y = 0;
    for j = 1:3
        e = others(j);
        q = Q(:,e);
        m = T.mul(h(e)+1, :);
        cost = cost + q(x{j}+1);
        y = bitxor(y, m(x{j}+1));
    end
    m = T.mul(T.inv(h(k)+1)+1, :);
    xk = m(y+1);                      % symbol that satisfies the check
    expected = accumarray(xk(:)+1, cost(:), [64 1], @min);
    verifyEqual(tc, R(:,k), expected - min(expected), 'AbsTol', 1e-10);
end
end

function testDegree2(tc)
T = tc.TestData.T;
h = [3 7];
Q = inf(64,2);
Q(10+1,1) = 0;                        % edge 1 is certainly symbol 10
Q(:,2) = 0;                           % edge 2 is unknown
R = nbldpc.decoder.checkNode(Q, h, T);
x2 = find(R(:,2) == 0) - 1;
verifyEqual(tc, numel(x2), 1);
verifyEqual(tc, bitxor(T.mul(3+1,10+1), T.mul(7+1,x2+1)), 0);
end
