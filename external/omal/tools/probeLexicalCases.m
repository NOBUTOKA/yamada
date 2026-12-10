function report = probeLexicalCases(options)
% probeLexicalCases Run every case of LEXICAL_CASES.md in MATLAB and compare what it does with the record.
%   REPORT = probeLexicalCases() runs the source of each case inside a
%   static method of a generated class, with func, and the names in the
%   "probeFunctions" field of the case, defined as functions that record
%   their arguments. It observes the calls to func, the
%   command window output, the identifier of the error that stops the
%   method, and for a token case the value of y. A source with a syntax
%   error, as codeIssues reports it, is not run. REPORT has one row per
%   case, and a case whose observation differs from its "observed" field
%   is listed with both.
%
%   probeLexicalCases(Update=true) also writes each observation into the
%   "observed" field of its case.
%
%   The probe executes the sources of LEXICAL_CASES.md, so run it only on
%   a copy of that file you trust. omal itself never executes source.
%
%   Example:
%       report = probeLexicalCases();
%       report(~report.Matches, :)
arguments (Input)
    options.Update (1, 1) logical = false
    options.File (1, 1) string = fullfile(fileparts(fileparts(mfilename("fullpath"))), "resources", "LEXICAL_CASES.md")
end
arguments (Output)
    report table
end

% Generate the classes in a folder of their own, removed with the path entry.
folder = tempname;
mkdir(folder);
writelines(recorderSource("func"), fullfile(folder, "func.m"));
addpath(folder);
cleanup = onCleanup(@() removeFolder(folder));

% Run each case and compare its observation with the recorded one.
lines = splitlines(string(fileread(options.File)));
cases = readCases(lines);
names = strings(numel(cases), 1);
matches = false(numel(cases), 1);
observedText = strings(numel(cases), 1);
recordedText = strings(numel(cases), 1);
for index = 1:numel(cases)
    current = cases(index);
    observed = jsonencode(observe(current, folder, index));
    names(index) = current.Name;
    observedText(index) = observed;
    if isfield(current.Expected, "observed")
        recordedText(index) = jsonencode(normalized(current.Expected.observed));
    end
    matches(index) = observedText(index) == recordedText(index);
    lines = withObserved(lines, current, observed);
end
report = table(names, matches, observedText, recordedText, ...
    VariableNames = ["Name", "Matches", "Observed", "Recorded"]);

% Write the observations back when asked, keeping the file's CRLF line breaks.
if options.Update
    text = join(lines, string(sprintf('\r\n')));
    fid = fopen(options.File, "w", "n", "UTF-8");
    fwrite(fid, char(text), "char");
    fclose(fid);
end
fprintf("%d of %d cases match their record.\n", nnz(matches), numel(matches));
end

function cases = readCases(lines)
% readCases Find each case with its section, the lines of its blocks, and its decoded json block.
arguments (Input)
    lines (:, 1) string
end
arguments (Output)
    cases (1, :) struct
end
cases = struct("Name", {}, "Section", {}, "Source", {}, "Expected", {}, "JsonOpen", {}, "JsonClose", {});
section = "";
name = "";
index = 1;
while index <= numel(lines)
    line = lines(index);
    if startsWith(line, "## ")
        section = extractAfter(line, "## ");
    elseif startsWith(line, "#### ")
        name = extractAfter(line, "#### ");
    elseif any(line == ["```matlab", "```json"]) && name ~= ""
        closing = index + find(lines(index + 1:end) == "```", 1);
        block = join(lines(index + 1:closing - 1), newline);
        if isempty(block), block = ""; end
        if line == "```matlab"
            source = block;
        else
            expected = jsondecode("{" + block + "}");
            if isfield(expected, "lineEnding") && expected.lineEnding == "CRLF"
                source = replace(source, newline, string(sprintf('\r\n')));
            end
            cases(end + 1) = struct("Name", name, "Section", section, "Source", source, ...
                "Expected", expected, "JsonOpen", index, "JsonClose", closing); %#ok<AGROW>
            name = "";
        end
        index = closing;
    end
    index = index + 1;
end
end

function observation = observe(current, folder, index)
% observe Run one case and return what MATLAB did.
arguments (Input)
    current (1, 1) struct
    folder (1, 1) string
    index (1, 1) double
end
arguments (Output)
    observation (1, 1) struct
end
% Each case gets a class of its own, so no earlier definition is reused.
className = "LexicalCase" + index;
expected = current.Expected;
valued = isfield(expected, "tokens");
given = "";
if isfield(expected, "given"), given = string(expected.given); end
if startsWith(current.Source, "classdef ")
    className = extractBetween(current.Source, "classdef ", newline);
    className = strtrim(className(1));
    source = current.Source;
    run = @() describeClass(className);
elseif isfield(expected, "context") && any(string(expected.context) == "properties")
    source = "classdef " + className + newline + "properties" + newline + current.Source + newline + "end" + newline + "end";
    run = @() describeClass(className);
else
    header = "function run()";
    if valued, header = "function y = run()"; end
    source = join(["classdef " + className, "methods (Static)", header, given, current.Source, "end", "end", "end"], newline);
    run = @() feval(className + ".run");
end
writelines(source, fullfile(folder, className + ".m"));
clear(className);

% Functions the case calls besides func record their calls too, and exist only while it runs.
recorders = strings(1, 0);
if isfield(expected, "probeFunctions"), recorders = string(expected.probeFunctions); end
for recorder = recorders
    writelines(recorderSource(recorder), fullfile(folder, recorder + ".m"));
end
removeRecorders = onCleanup(@() arrayfun(@(recorder) delete(fullfile(folder, recorder + ".m")), recorders));
rehash path;

% A source MATLAB cannot parse is not run; the observation says so.
issues = codeIssues(fullfile(folder, className + ".m"), CodeAnalyzerConfiguration = "factory").Issues;
if any(issues.Severity == "error")
    observation = struct("error", "(syntax error)");
    return
end

% Run the case with the calls to func and the output captured.
setappdata(groot, "omalProbeCalls", strings(1, 0));
value = [];
failure = "";
runner = @() runCase(run, valued);
output = evalc("[value, failure] = runner();");
calls = getappdata(groot, "omalProbeCalls");
rmappdata(groot, "omalProbeCalls");
clear removeRecorders
rehash path;

observation = struct();
if ~isempty(calls), observation.calls = cellstr(calls); end
% Hyperlinks in the output depend on the desktop, so only their text is kept.
output = regexprep(string(output), "<a [^>]*>|</a>", "");
output = strip(output, "right", newline);
if output ~= "", observation.output = output; end
if failure ~= "", observation.error = failure; end
if valued && failure == "", observation.value = string(mat2str(value)); end
observation = normalized(observation);
end

function [value, failure] = runCase(run, valued)
% runCase Call RUN and return its value, or the identifier of the error it throws.
arguments (Input)
    run (1, 1) function_handle
    valued (1, 1) logical
end
arguments (Output)
    value
    failure (1, 1) string
end
value = [];
failure = "";
try
    if valued
        value = run();
    else
        run();
    end
catch exception
    failure = string(exception.identifier);
    if failure == "", failure = "(no identifier)"; end
end
end

function describeClass(className)
% describeClass Print the properties a class defines with their default values.
arguments (Input)
    className (1, 1) string
end
metaclass = meta.class.fromName(className);
for property = reshape(metaclass.PropertyList, 1, [])
    if property.HasDefault
        fprintf("%s = %s\n", property.Name, mat2str(property.DefaultValue));
    else
        fprintf("%s\n", property.Name);
    end
end
end

function observation = normalized(observation)
% normalized Order the fields of an observation and make calls a list, so equal observations encode alike.
arguments (Input)
    observation (1, 1) struct
end
arguments (Output)
    observation (1, 1) struct
end
result = struct();
for field = ["calls", "output", "error", "value"]
    if isfield(observation, field)
        value = observation.(field);
        if field == "calls", value = cellstr(string(value)); value = reshape(value, 1, []); else, value = string(value); end
        result.(field) = value;
    end
end
observation = result;
end

function lines = withObserved(lines, current, observed)
% withObserved Put OBSERVED as the last member of the case's json block, replacing an earlier observation.
arguments (Input)
    lines (:, 1) string
    current (1, 1) struct
    observed (1, 1) string
end
arguments (Output)
    lines (:, 1) string
end
% Lines change count only inside this case, so later cases are found again by name.
open = find(lines == "#### " + current.Name, 1);
open = open + find(lines(open + 1:end) == "```json", 1);
close = open + find(lines(open + 1:end) == "```", 1);
members = lines(open + 1:close - 1);
members = members(~startsWith(members, """observed"""));
members(end) = regexprep(members(end), ",$", "");
members(end) = members(end) + ",";
members(end + 1) = """observed"": " + observed;
lines = [lines(1:open); members(:); lines(close:end)];
end

function source = recorderSource(name)
% recorderSource Return the source of a function NAME that records each call with its arguments.
arguments (Input)
    name (1, 1) string
end
arguments (Output)
    source (:, 1) string
end
source = [
    "function " + name + "(varargin)"
    "% " + name + " Record a call and its arguments for probeLexicalCases."
    "texts = string(cellfun(@mat2str, varargin, UniformOutput = false));"
    "calls = getappdata(groot, ""omalProbeCalls"");"
    "setappdata(groot, ""omalProbeCalls"", [calls, """ + name + "("" + join([""""; texts(:)], "", "").extractAfter(2) + "")""]);"
    "end"];
end

function removeFolder(folder)
% removeFolder Remove the generated classes and their path entry.
arguments (Input)
    folder (1, 1) string
end
rmpath(folder);
rmdir(folder, "s");
end

%{
Copyright (C) 2026 Nobuto Kaitoh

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
