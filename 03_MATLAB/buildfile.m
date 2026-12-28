function plan = buildfile
plan = buildplan(localfunctions);
plan.DefaultTasks = "test";
end

function testTask(~)
assertSuccess(runtests("tests"));
end
