classdef SourceParseProgress < handle
    % SourceParseProgress Show whole-source parsing in one editor window.
    %   Each editor owns one instance for its figure. The editor shows the
    %   notification itself around the parses it starts directly (Open, Reload,
    %   and the Save checkpoint), and follows its displayed document's
    %   yamada.model.SourceParseNotice for the parses that document's commands
    %   run. The parser and the model create no UI and never look up an editor.
    %
    %   Example:
    %       progress = yamada.source.SourceParseProgress(figure);
    %       progress.follow(document.ParseNotice);
    %       shown = progress.show("Loading", "Loading source..."); %#ok<NASGU>

    properties (SetAccess = private)
        % Parent - Editor figure that owns the notification.
        Parent matlab.ui.Figure
        % Dialog - Active parsing notification, empty while none is open.
        Dialog matlab.ui.dialog.ProgressDialog = matlab.ui.dialog.ProgressDialog.empty
    end

    properties (Access = private)
        Listeners event.listener = event.listener.empty
        NoticeCleanup onCleanup = onCleanup.empty
    end

    events
        % Started - A parsing notification opened.
        Started
        % Finished - The notification closed after success or failure.
        Finished
    end

    methods
        function obj = SourceParseProgress(parent)
            % SourceParseProgress Create the notification owner for one editor figure.
            arguments (Input)
                parent (1, 1) matlab.ui.Figure
            end
            arguments (Output)
                obj (1, 1) yamada.source.SourceParseProgress
            end
            obj.Parent = parent;
        end

        function delete(obj)
            % delete Release listeners and close any open notification without closing the editor.
            delete(obj.Listeners);
            obj.finish(obj.Dialog);
        end

        function cleanup = show(obj, title, message, parent)
            % show Open a notification now and close it when the returned cleanup is released.
            %   The notification opens over parent, the editor figure by default,
            %   so a modal window over the editor can show it instead. Nothing
            %   opens while that figure is hidden or another notification is open.
            arguments (Input)
                obj (1, 1) yamada.source.SourceParseProgress
                title (1, 1) string
                message (1, 1) string
                parent matlab.ui.Figure {mustBeScalarOrEmpty} = matlab.ui.Figure.empty
            end
            arguments (Output)
                cleanup (1, 1) onCleanup
            end
            if isempty(parent), parent = obj.Parent; end
            dialog = obj.open(title, message, parent);
            cleanup = onCleanup(@() obj.finish(dialog));
        end

        function follow(obj, notice)
            % follow Show "Loading source..." for the parses announced by one document's notice.
            arguments (Input)
                obj (1, 1) yamada.source.SourceParseProgress
                notice yamada.model.SourceParseNotice {mustBeScalarOrEmpty}
            end
            % Following a new document stops following the previous one.
            delete(obj.Listeners);
            obj.Listeners = event.listener.empty;
            obj.NoticeCleanup = onCleanup.empty;
            if isempty(notice), return, end
            obj.Listeners = [addlistener(notice, "Started", @(~, ~) obj.noticeStarted()), ...
                addlistener(notice, "Finished", @(~, ~) obj.noticeFinished())];
        end

        function finish(obj, dialog)
            % finish Close only the matching notification, including error cleanup.
            arguments (Input)
                obj (1, 1) yamada.source.SourceParseProgress
                dialog matlab.ui.dialog.ProgressDialog
            end
            if isempty(dialog) || ~isvalid(obj), return, end
            if ~isempty(obj.Dialog) && isequal(obj.Dialog, dialog)
                obj.Dialog = matlab.ui.dialog.ProgressDialog.empty;
                if isvalid(dialog), close(dialog); end
                notify(obj, "Finished");
            end
        end
    end

    methods (Access = private)
        function dialog = open(obj, title, message, parent)
            % open Create the modal notification when its figure can show one.
            arguments (Input)
                obj (1, 1) yamada.source.SourceParseProgress
                title (1, 1) string
                message (1, 1) string
                parent (1, 1) matlab.ui.Figure
            end
            arguments (Output)
                dialog matlab.ui.dialog.ProgressDialog
            end
            dialog = matlab.ui.dialog.ProgressDialog.empty;
            if ~isvalid(parent) || parent.Visible ~= "on" || ~isempty(obj.Dialog), return, end
            dialog = uiprogressdlg(parent, "Title", title, "Message", message, ...
                "Indeterminate", "on", "Cancelable", "off");
            obj.Dialog = dialog;
            notify(obj, "Started");
            % Let the dialog render before the synchronous parse blocks the event queue.
            drawnow nocallbacks
        end

        function noticeStarted(obj)
            % noticeStarted Open the loading notification for a document command's parse.
            arguments (Input)
                obj (1, 1) yamada.source.SourceParseProgress
            end
            obj.NoticeCleanup = obj.show("Loading", "Loading source...");
        end

        function noticeFinished(obj)
            % noticeFinished Close the notification opened for the announced parse.
            arguments (Input)
                obj (1, 1) yamada.source.SourceParseProgress
            end
            obj.NoticeCleanup = onCleanup.empty;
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
