function results = runYamadaFullTestPartition(selection, shard, shardCount)
% runYamadaFullTestPartition Run a subset of the full suite in this MATLAB session.
%   Use "all" for every test, "non-ui" for the tests without the ui tag, or
%   a tag for the tests that carry it. A tag may contain the wildcards * and
%   ?, as in runYamadaTests. When splitting across CI jobs, pass a one-based
%   shard and the total shard count. Classes stay intact within the selected
%   subset. Like the full profile of runYamadaTests, it compares every
%   fast-path property commit with the full path
%   (yamada.validation.ShadowVerification) and restores the previous switch on
%   exit.
arguments (Input)
    selection (1, 1) string
    shard (1, 1) double {mustBeInteger, mustBePositive} = 1
    shardCount (1, 1) double {mustBeInteger, mustBePositive} = 1
end
arguments (Output)
    results (1, :) matlab.unittest.TestResult
end

% Select the requested tests from the full profile.
suite = selectYamadaTests("full", string.empty(1, 0));
fullCount = numel(suite);
if selection == "non-ui"
    suite = suite(~arrayfun(@(test) any(strcmp(test.Tags, "ui")), suite));
elseif selection ~= "all"
    suite = selectIf(suite, "Tag", selection);
    if isempty(suite)
        error("yamada:TestSelection:UnknownSelection", ...
            "%s is neither ""all"", ""non-ui"", nor a tag pattern that matches a test.", selection);
    end
end
isUi = arrayfun(@(test) any(strcmp(test.Tags, "ui")), suite);

% Assign every selected class exactly once using deterministic size estimates.
[classNames, ~, classIndex] = unique(extractBefore(string({suite.Name}), "/"));
if shard > shardCount || shardCount > numel(classNames)
    error("yamada:TestSelection:InvalidPartition", ...
        "Shard %d of %d cannot be selected from %d test classes.", ...
        shard, shardCount, numel(classNames));
end
classCosts = accumarray(classIndex(:), 1 + 3 * isUi(:));
[~, order] = sort(classCosts, "descend");
costByShard = zeros(1, shardCount);
shardByClass = zeros(size(classNames));
for index = order.'
    [~, nextShard] = min(costByShard);
    shardByClass(index) = nextShard;
    costByShard(nextShard) = costByShard(nextShard) + classCosts(index);
end
selected = shardByClass(classIndex) == shard;
% Turn shadow verification on for this partition and restore the caller's switch on exit.
[shadow, previousShadow] = configureShadowVerification("full", string.empty(1, 0));
restoreShadow = onCleanup(@() yamada.validation.ShadowVerification.enable(previousShadow));
fprintf("FULL_SHARD Selection=%s Index=%d Shards=%d Full=%d Included=%d Selected=%d UI=%d Shadow=%d\n", ...
    selection, shard, shardCount, fullCount, numel(suite), nnz(selected), nnz(selected & isUi), shadow);

% Report skips separately from failures for CI and local acceptance records.
started = tic;
results = run(suite(selected));
fprintf("FULL_SHARD_RESULT Index=%d Passed=%d Failed=%d Incomplete=%d Wall=%.3f\n", ...
    shard, sum([results.Passed]), sum([results.Failed]), sum([results.Incomplete]), toc(started));
assertSuccess(results);
end

%{
Copyright (C) 2026-2027 Nobuto Kaitoh

This file is part of yamada.

yamada is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

yamada is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with yamada. If not, see <https://www.gnu.org/licenses/>.
%}
