classdef SourceEffectSummary
    % SourceEffectSummary Derive document-wide execution flags from already bound settings.
    %   This summary inspects model values and catalog metadata only. It neither
    %   parses source text nor evaluates application expressions or callbacks.
    methods (Static)
        function refresh(document)
            % refresh Update execution-effect flags after loading or a proven structural edit.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
            end
            % Construction callbacks can mutate any previously created object.
            registry = yamada.model.ComponentRegistry.current();
            document.Metadata.HasUnresolvedLifecycleEffects = false;
            document.Metadata.HasUnresolvedExecutableEffects = false;
            document.Metadata.HasUnrecognizedSetter = false;
            for member = document.Components
                sourceOnly = member.isReleaseUnavailable();
                if ~sourceOnly, concrete = registry.get(member.Factory, member.CreationArguments); end
                for setting = member.Settings
                    if setting.ValueKind == "expression"
                        % A call is a name, or the last name of a dotted chain, followed by a parenthesis; a handle defers it.
                        reading = yamada.source.ComponentReference.expressionReading(setting.SourceExpression);
                        deferred = ~isempty(reading.Tokens.Kind) && reading.Tokens.Kind(1) == "@";
                        calls = arrayfun(@(entry) entry.Call && (entry.ChainStart == 1 || ...
                            ~any(reading.Tokens.Kind(entry.ChainStart - 1) == ["@", "."])), ...
                            yamada.source.ComponentReference.occurrences(reading));
                        blocked = string({document.Metadata.InitializationContext.Layout.Methods.Name});
                        inert = yamada.source.InitializationSourceAnalyzer.isLiteralDataCall(setting.SourceExpression, blocked);
                        if ~deferred && ~inert && any(calls)
                            document.Metadata.HasUnresolvedExecutableEffects = true;
                        end
                    end
                    % Audited execution triggers can mutate other components, not only this setter's receiver.
                    if any(setting.Path == ["Parent", "Children"]) || ...
                            (member.Factory == "uitoggletool" && setting.Path == "State") || ...
                            (member.Factory == "uihtml" && any(setting.Path == ["HTMLSource", "Data"]))
                        document.Metadata.HasUnresolvedExecutableEffects = true;
                    end
                    if setting.Path == "CreateFcn" && setting.Method == "nameValue" && ...
                            ~(setting.ValueKind == "literal" && isempty(setting.LiteralValue))
                        document.Metadata.HasUnresolvedLifecycleEffects = true;
                    end
                    % A cataloged setting excluded by the runtime release remains source-owned.
                    if setting.Method ~= "functionCall" && ~sourceOnly && ~any(string({concrete.Properties.Path}) == setting.Path) && ...
                            ~any(setting.Path == ["Layout.Row", "Layout.Column", yamada.model.AxesInspectorProperties.paths(member.Factory)]) && ...
                            ~registry.isUnavailableSourceProperty(concrete.Id, setting.Path)
                        document.Metadata.HasUnrecognizedSetter = true;
                    end
                end
            end

        end
    end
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
