classdef AxesInspectorProperties
    % AxesInspectorProperties Define editable text members and geographic formatting.
    %   This surface describes owned axes settings without holding graphics handles.

    properties (Constant)
        % Names - Supported details in presentation order.
        Names string = ["Color","FontName","FontSize","FontWeight","FontAngle","Interpreter"]

        % Formats - Documented geographic tick label formats.
        Formats string = ["dd","dm","dms","-dd","-dm","-dms"]

        % AxisStyles - Aspect-ratio keywords of axis offered in the Inspector.
        %   normal also represents axes without such a call, whose ratios stay automatic.
        %   vis3d is a separate toggle because it combines with these keywords.
        AxisStyles string = ["normal","equal","image","square"]
    end

    methods (Static)
        function result = groups(factory)
            % groups List text objects available on the specified axes factory.
            arguments (Input)
                factory (1,1) string
            end
            arguments (Output)
                result (1,:) string
            end
            result = strings(1,0);
            if factory == "colorbar", result = "Label"; return, end
            if any(factory == yamada.model.ColorbarDefinition.Targets)
                result = ["Title","Subtitle"];
            end
            if any(factory == ["axes","uiaxes"])
                result = [result "XLabel" "YLabel" "ZLabel"];
            end
        end

        function keywords = axisKeywords(settings)
            % axisKeywords Return the keyword of each recorded axis style token.
            arguments (Input)
                settings yamada.model.PropertySetting
            end
            arguments (Output)
                keywords (1,:) string
            end
            keywords = strings(1,numel(settings));
            for index = 1:numel(settings)
                keywords(index) = string(settings(index).LiteralValue);
            end
        end

        function [style, vis3d, active] = axisKeywordState(settings)
            % axisKeywordState Resolve the shown axis style and whether vis3d is in effect.
            %   settings are the AxisStyle tokens in execution order. The style is the
            %   last keyword other than vis3d, or normal without one. vis3d is in effect
            %   when a vis3d token follows the last normal, which returns its Modes to
            %   auto; active indexes those vis3d tokens.
            arguments (Input)
                settings yamada.model.PropertySetting
            end
            arguments (Output)
                style (1,1) string
                vis3d (1,1) logical
                active (1,:) double
            end
            keywords = yamada.model.AxesInspectorProperties.axisKeywords(settings);
            styles = keywords(keywords ~= "vis3d");
            style = "normal";
            if ~isempty(styles), style = styles(end); end
            reset = find(keywords == "normal",1,"last");
            if isempty(reset), reset = 0; end
            active = find(keywords == "vis3d");
            active = active(active > reset);
            vis3d = ~isempty(active);
        end

        function result = rulerPaths(factory)
            % rulerPaths Return the supported numeric ruler details on this factory.
            arguments (Input)
                factory (1,1) string
            end
            arguments (Output)
                result (1,:) string
            end

            result = strings(1,0);
            if any(factory == ["axes","uiaxes"])
                axesNames = ["XAxis","YAxis","ZAxis"];
                result = [axesNames + ".TickLabelFormat", axesNames + ".Exponent", axesNames + ".SecondaryLabel.String"];
            elseif factory == "polaraxes"
                result = ["RAxis.TickLabelFormat","ThetaAxis.TickLabelFormat","ThetaAxis.TickLabelRotation"];
            end
        end

        function result = paths(factory)
            % paths Return the owned settings editable through the axes Inspector.
            arguments (Input)
                factory (1,1) string
            end
            arguments (Output)
                result (1,:) string
            end
            result = strings(1,0);
            for group = yamada.model.AxesInspectorProperties.groups(factory)
                result = [result group + "." + ["String" yamada.model.AxesInspectorProperties.Names]]; %#ok<AGROW>
            end
            result = [result yamada.model.AxesInspectorProperties.rulerPaths(factory)];
            if factory == "geoaxes", result(end+1) = "TickLabelFormat"; end
            if any(factory == yamada.model.ColorbarDefinition.Targets), result(end+1) = "Colormap"; end
        end

        function texts = automaticTexts(factory, path)
            % automaticTexts Return the text values whose automatic value an axes setting shapes.
            %   TitleFontSizeMultiplier, for example, scales the automatic Title and Subtitle
            %   sizes and is ignored by a text with an explicit FontSize. The text Modes are
            %   not public, so these settings cannot select automatic text.
            arguments (Input)
                factory (1,1) string
                path (1,1) string
            end
            arguments (Output)
                texts (1,:) string
            end

            texts = strings(1,0);
            groups = yamada.model.AxesInspectorProperties.groups(factory);
            if ~any(groups == "Title"), return, end
            switch path
                case "TitleFontSizeMultiplier"
                    texts = ["Title","Subtitle"] + ".FontSize";
                case "LabelFontSizeMultiplier"
                    texts = groups(endsWith(groups,"Label")) + ".FontSize";
                case "TitleFontWeight"
                    texts = "Title.FontWeight";
                case "SubtitleFontWeight"
                    texts = "Subtitle.FontWeight";
            end
        end

        function definitionsOut = extend(factory, definitions)
            % extend Supply definitions for text members and geographic tick format.
            arguments (Input)
                factory (1,1) string
                definitions yamada.model.PropertyDefinition
            end
            arguments (Output)
                definitionsOut yamada.model.PropertyDefinition
            end
            definitionsOut = reshape(definitions,1,[]);
            groups = yamada.model.AxesInspectorProperties.groups(factory);
            if isempty(groups), return, end
            if any(factory == yamada.model.ColorbarDefinition.Targets)
                mapIndex = find(string({definitionsOut.Path}) == "Colormap",1);
                metadata = struct("category","Color and Transparency Maps","editor","colormap", ...
                    "previewPolicy","apply","absoluteGeometryImpact",false,"gridGeometryImpact","none", ...
                    "application",struct("effectStatus","independent","effectReason", ...
                    "The RGB matrix changes the color mapping without changing axes geometry."), ...
                    "valueSchema",struct("kind","literal","shape","matrix", ...
                    "matlabClasses","double","allowsEmpty",false));
                mapDefinition = yamada.model.PropertyDefinition("Colormap",[],false,true,metadata);
                if isempty(mapIndex)
                    definitionsOut(end+1) = mapDefinition;
                else
                    definitionsOut(mapIndex) = mapDefinition;
                end
            end
            % Retain the original object-level definitions for source compatibility.
            for index = 1:numel(groups)
                group = groups(index);
                display = replace(group,["XLabel","YLabel","ZLabel"],["X Label","Y Label","Z Label"]);
                for member = ["String" yamada.model.AxesInspectorProperties.Names]
                    metadata = struct("category","Labels","displayName",display,"order",index, ...
                        "axesTextMember",member,"axesTextGroup",group,"editor","text");
                    seed = [];
                    switch member
                        case "String"
                            metadata.editor = "multilineText";
                            seed = "";
                        case "Color"
                            metadata.editor = "color";
                        case "FontSize"
                            metadata.editor = "number";
                            metadata.valueSchema = struct("minimum",0,"exclusiveMinimum",true);
                        case "FontWeight"
                            metadata.editor = "enum";
                            metadata.valueSchema = struct("values",["normal","bold"]);
                        case "FontAngle"
                            metadata.editor = "enum";
                            metadata.valueSchema = struct("values",["normal","italic"]);
                        case "Interpreter"
                            metadata.editor = "enum";
                            metadata.valueSchema = struct("values",["tex","latex","none"]);
                    end
                    definitionsOut(end+1) = yamada.model.PropertyDefinition(group+"."+member, ...
                        seed,member=="String",true,metadata); %#ok<AGROW>
                end
            end
            % Setting the axes FontSize returns every axes text size to automatic, so the
            % axes FontSize declares those sizes as affected and applied after itself.
            % A FontSize that already affects every state already covers those sizes.
            sizes = groups(groups ~= "Label") + ".FontSize";
            fontIndex = find(string({definitionsOut.Path}) == "FontSize",1);
            if ~isempty(sizes) && ~isempty(fontIndex) && ~definitionsOut(fontIndex).Application.AffectsAll
                font = definitionsOut(fontIndex);
                metadata = font.Metadata;
                relations = font.Application.relationData(sizes);
                for target = sizes
                    relations{end+1} = struct("path",char(target),"effect","setAutomaticValue"); %#ok<AGROW>
                end
                metadata.application.affectedPaths = relations;
                definitionsOut(fontIndex) = yamada.model.PropertyDefinition(font.Path, ...
                    font.DefaultValue,font.HasDefault,font.IsEditable,metadata);
            end
            for path = yamada.model.AxesInspectorProperties.rulerPaths(factory)
                axisName = extractBefore(path,"Axis.");
                member = extractAfter(path,".");
                editor = "number";
                valueClass = "double";
                seed = 0;
                switch member
                    case "TickLabelFormat"
                        label = "Tick Label Format";
                        editor = "text";
                        valueClass = ["char","string"];
                        seed = "";
                    case "SecondaryLabel.String"
                        label = "Secondary Label";
                        editor = "text";
                        valueClass = ["char","string"];
                        seed = "";
                    case "TickLabelRotation"
                        label = "Tick Label Rotation";
                    case "Exponent"
                        label = "Exponent";
                end
                metadata = struct("category","Rulers","displayName",axisName + " " + label, ...
                    "editor",editor,"previewPolicy","apply", ...
                    "valueSchema",struct("kind","literal","shape","scalar","matlabClasses",valueClass));
                definitionsOut(end+1) = yamada.model.PropertyDefinition(path,seed,false,true,metadata); %#ok<AGROW>
            end
            if any(factory == ["axes","uiaxes"])
                % The keyword of the last axis call; its effects are recorded as separate settings.
                metadata = struct("category","Position","displayName","Axis Style", ...
                    "editor","enum","previewPolicy","skip", ...
                    "valueSchema",struct("values",yamada.model.AxesInspectorProperties.AxisStyles));
                definitionsOut(end+1) = yamada.model.PropertyDefinition("AxisStyle","normal",true,true,metadata);
                % Whether a vis3d keyword after the last normal freezes the ratios and view angle.
                metadata = struct("category","Position","displayName","Axis Vis3d", ...
                    "editor","logical","previewPolicy","skip");
                definitionsOut(end+1) = yamada.model.PropertyDefinition("AxisVis3d",false,true,true,metadata);
            end
            if factory == "geoaxes"
                metadata = struct("category","Maps","displayName","Geographic Limits", ...
                    "editor","geographicLimits","previewPolicy","skip");
                definitionsOut(end+1) = yamada.model.PropertyDefinition("GeographicLimits","",true,true,metadata);
                index = find(string({definitionsOut.Path}) == "TickLabelFormat",1);
                if ~isempty(index)
                    previous = definitionsOut(index);
                    metadata = previous.Metadata;
                    metadata.editor = "enum";
                    metadata.auditDisposition = "editable";
                    metadata.previewPolicy = "apply";
                    metadata.valueSchema = struct("values",yamada.model.AxesInspectorProperties.Formats);
                    definitionsOut(index) = yamada.model.PropertyDefinition(previous.Path,"dms",true,true,metadata);
                end
            end
        end

        function [shared, canShare, titleValue] = subtitleLink(component, path)
            % subtitleLink Resolve an existing shared source argument and reversible override.
            arguments (Input)
                component (1,1) yamada.model.ComponentRecord
                path (1,1) string
            end
            arguments (Output)
                shared (1,1) logical
                canShare (1,1) logical
                titleValue
            end
            shared = false; canShare = false; titleValue = [];
            if ~startsWith(path,"Subtitle.") || path == "Subtitle.String", return, end
            title = component.getSettings("Title." + extractAfter(path,"Subtitle."));
            subtitle = component.getSettings(path);
            if isempty(title) || isempty(subtitle), return, end
            title = title(end);
            if ~title.IsCertain || title.ValueKind ~= "literal" || title.Method ~= "functionCall", return, end
            for index = numel(subtitle):-1:1
                item = subtitle(index);
                if item.IsCertain && item.Method == "functionCall" && ...
                        isequal(item.SourceSpan,title.SourceSpan) && isequal(item.ValueSpan,title.ValueSpan)
                    shared = index == numel(subtitle);
                    later = subtitle(index+1:end);
                    canShare = shared || (numel(later) == 1 && later.IsCertain && ...
                        later.IsEditable && later.Method == "assignment");
                    titleValue = title.LiteralValue;
                    return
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
